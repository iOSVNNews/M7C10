// SPDX-License-Identifier: GPL-3.0-only
//
//  AnimatedImageView.swift
//  Smooth, memory-safe animated previews (GIF / APNG / WebP) for grids.
//
//  Instead of decoding every frame up front (a 180-frame wallpaper GIF would
//  take ~160 MB), frames are streamed: only the compressed file and the frame
//  on screen live in memory, the next frame is decoded on a background queue,
//  and playback pauses whenever the cell leaves the screen.
//

import SwiftUI
import UIKit
import ImageIO

struct AnimatedImageView: UIViewRepresentable {
    let url: URL?
    var animate: Bool = true
    var contentMode: UIView.ContentMode = .scaleAspectFill
    /// Longest edge of a decoded frame, in pixels. Sources smaller than this
    /// are decoded at their native size.
    var maxPixelSize: Int = 720

    func makeUIView(context: Context) -> AnimatedFrameView {
        let view = AnimatedFrameView()
        view.contentMode = contentMode
        view.clipsToBounds = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AnimatedFrameView, context: Context) {
        uiView.contentMode = contentMode
        uiView.load(url: url, animate: animate, maxPixelSize: maxPixelSize)
    }

    static func dismantleUIView(_ uiView: AnimatedFrameView, coordinator: ()) {
        uiView.reset()
    }
}

// MARK: - View

/// Never reports an intrinsic size, so SwiftUI sizes it from the layout (a
/// fixed-aspect card) instead of the image's pixel size.
final class AnimatedFrameView: UIImageView {
    private var key: String?
    private var task: URLSessionDataTask?
    private var player: FramePlayer?

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    func load(url: URL?, animate: Bool, maxPixelSize: Int) {
        let newKey = url.map { "\($0.absoluteString)|\(animate)|\(maxPixelSize)" }
        guard newKey != key else { return }
        reset()
        key = newKey
        guard let url, let newKey else { return }

        if let data = PreviewDataCache.shared.data(for: url) {
            configure(with: data, animate: animate, maxPixelSize: maxPixelSize, key: newKey)
            return
        }
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
        task = URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let data, !data.isEmpty else { return }
            if let http = response as? HTTPURLResponse, !(200..<300 ~= http.statusCode) { return }
            PreviewDataCache.shared.store(data, for: url)
            Task { @MainActor in
                guard let self, self.key == newKey else { return }
                self.configure(with: data, animate: animate, maxPixelSize: maxPixelSize, key: newKey)
            }
        }
        task?.resume()
    }

    private func configure(with data: Data, animate: Bool, maxPixelSize: Int, key: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let player = FramePlayer(data: data, maxPixelSize: maxPixelSize)
            let first = player?.frame(at: 0)
            Task { @MainActor in
                guard let self, self.key == key else { return }
                self.image = first
                guard animate, let player, player.isAnimated else { return }
                player.onFrame = { [weak self] frame in self?.image = frame }
                self.player = player
                if self.window != nil { player.start() }
            }
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        key = nil
        image = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { player?.stop() } else { player?.start() }
    }
}

// MARK: - Frame player

/// Streams frames from a CGImageSource, timed by a display link.
final class FramePlayer: @unchecked Sendable {
    private let source: CGImageSource
    private let delays: [Double]
    private let frameCount: Int
    private let maxPixelSize: Int
    private let needsDownscale: Bool
    private let queue = DispatchQueue(label: "samae.preview.decode", qos: .userInitiated)

    var onFrame: (@MainActor @Sendable (UIImage) -> Void)?
    private var link: CADisplayLink?
    private var index = 0
    private var elapsed: CFTimeInterval = 0
    private var lastTimestamp: CFTimeInterval = 0
    private var decoding = false

    var isAnimated: Bool { frameCount > 1 }

    init?(data: Data, maxPixelSize: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        self.source = source
        self.frameCount = count
        self.maxPixelSize = maxPixelSize
        var delays: [Double] = []
        delays.reserveCapacity(count)
        for i in 0..<count { delays.append(Self.frameDuration(source, i)) }
        self.delays = delays
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            needsDownscale = max(w, h) > maxPixelSize
        } else {
            needsDownscale = true
        }
    }

    deinit {
        // A display link must be invalidated on the thread it runs on (main).
        if let link {
            if Thread.isMainThread { link.invalidate() }
            else { DispatchQueue.main.async { link.invalidate() } }
        }
    }

    /// Decodes one fully composited frame (ImageIO handles GIF disposal).
    func frame(at index: Int) -> UIImage? {
        let cg: CGImage?
        if needsDownscale {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            cg = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
        } else {
            cg = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        return cg.map { UIImage(cgImage: $0) }
    }

    func start() {
        guard isAnimated, link == nil else { return }
        lastTimestamp = 0
        let link = CADisplayLink(target: DisplayLinkProxy(self), selector: #selector(DisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        guard lastTimestamp != 0 else { lastTimestamp = now; return }
        elapsed += now - lastTimestamp
        lastTimestamp = now
        guard !decoding, elapsed >= delays[index] else { return }
        elapsed -= delays[index]
        if elapsed > 0.5 { elapsed = 0 } // after a stall, don't fast-forward
        let next = (index + 1) % frameCount
        decoding = true
        queue.async { [weak self] in
            guard let self else { return }
            let image = self.frame(at: next)
            Task { @MainActor in
                self.decoding = false
                self.index = next
                if let image { self.onFrame?(image) }
            }
        }
    }

    private static func frameDuration(_ source: CGImageSource, _ index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return 0.1 }
        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            return clamp((gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif[kCGImagePropertyGIFDelayTime] as? Double))
        }
        if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            return clamp((png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double) ?? (png[kCGImagePropertyAPNGDelayTime] as? Double))
        }
        if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            return clamp((webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double) ?? (webp[kCGImagePropertyWebPDelayTime] as? Double))
        }
        return 0.1
    }

    private static func clamp(_ value: Double?) -> Double {
        guard let value, value >= 0.011 else { return 0.1 }
        return value
    }
}

/// Breaks the CADisplayLink → target retain cycle.
private final class DisplayLinkProxy: NSObject {
    weak var target: FramePlayer?
    init(_ target: FramePlayer) { self.target = target }
    @objc func tick(_ link: CADisplayLink) { target?.tick(link) }
}

// MARK: - Cache

/// Size-capped cache of the compressed preview files (not decoded frames),
/// so scrolling back never re-downloads and memory stays small.
final class PreviewDataCache: @unchecked Sendable {
    static let shared = PreviewDataCache()
    private let cache: NSCache<NSURL, NSData> = {
        let c = NSCache<NSURL, NSData>()
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()

    func data(for url: URL) -> Data? { cache.object(forKey: url as NSURL) as Data? }
    func store(_ data: Data, for url: URL) {
        cache.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
    }
}
