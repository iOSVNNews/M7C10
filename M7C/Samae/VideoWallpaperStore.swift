// SPDX-License-Identifier: GPL-3.0-only
//
//  VideoWallpaperStore.swift
//  Imports a short video and turns it into a PosterBoard (Collections) video
//  wallpaper. Ported from leminlimez's Pocket Poster (VideoHandler), which is
//  GPL-3.0. The generated descriptor is installed through PosterStore so it
//  uses the same container, dedupe, id randomization and manifest tracking as
//  .tendies pack imports.
//

import Foundation
import AVFoundation
import UIKit
import CoreTransferable

private extension CGImage {
    var jpg: Data? { UIImage(cgImage: self).jpegData(compressionQuality: 0.7) }
}

/// A picked video, copied into the app's Documents/Videos folder so it is
/// readable after the security-scoped original goes away.
struct Movie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let videoFolder = FileManager.default
                .urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Videos", conformingTo: .directory)
            if !FileManager.default.fileExists(atPath: videoFolder.path()) {
                try? FileManager.default.createDirectory(at: videoFolder, withIntermediateDirectories: true)
            }
            let copy = videoFolder.appending(path: "\(UUID()).mp4")
            if FileManager.default.fileExists(atPath: copy.path()) {
                try FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

enum VideoWallpaperError: LocalizedError {
    case tooLong(Double)
    case noTrack
    case resourceMissing
    var errorDescription: String? {
        switch self {
        case .tooLong(let max):
            return String(format: L("The video is too long. Use a clip up to %d seconds."), Int(max))
        case .noTrack: return L("Could not read a video track from that file.")
        case .resourceMissing: return L("The video wallpaper template is missing from the app bundle.")
        }
    }
}

enum VideoWallpaperStore {
    private static let fm = FileManager.default
    static let maxDurationSecs = 12.0

    private static func documents() -> URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func isVideoTooLong(at url: URL) async -> Bool {
        guard let d = try? await AVURLAsset(url: url).load(.duration) else { return false }
        return CMTimeGetSeconds(d) > maxDurationSecs
    }

    /// Imports the video at `url`, builds the Core Animation wallpaper and
    /// installs it into PosterBoard's Collections provider.
    @discardableResult
    static func importVideo(from url: URL, autoReverses: Bool,
                            label: String = "Video wallpaper",
                            log: (String) -> Void = { _ in }) async throws -> String {
        if await isVideoTooLong(at: url) { throw VideoWallpaperError.tooLong(maxDurationSecs) }
        let descriptor = try await createCaml(from: url, autoReverses: autoReverses, log: log)
        let temp = descriptor.deletingLastPathComponent()
        defer { try? fm.removeItem(at: temp) }
        return try PosterStore.installLocalDescriptor(at: descriptor,
                                                      ext: PosterStore.collectionsExt,
                                                      label: label, log: log)
    }

    /// Builds the video wallpaper descriptor on disk and returns the descriptor
    /// folder (the copied `videoCAML` template, now filled with frames + CAML).
    static func createCaml(from url: URL, autoReverses: Bool,
                           log: (String) -> Void = { _ in }) async throws -> URL {
        let base = documents().appendingPathComponent(UUID().uuidString, conformingTo: .directory)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)

        guard let rc = Bundle.main.url(forResource: "VideoCAML", withExtension: nil) else {
            throw VideoWallpaperError.resourceMissing
        }
        let descriptor = base.appendingPathComponent("videoCAML")
        try fm.copyItem(at: rc, to: descriptor)

        let coreAnimDir = descriptor.appending(path: "versions/1/contents/9183.Custom-810w-1080h@2x~ipad.wallpaper/9183.Custom_Background-810w-1080h@2x~ipad.ca")
        let assetsFolder = coreAnimDir.appendingPathComponent("assets", conformingTo: .directory)
        if !fm.fileExists(atPath: assetsFolder.path()) {
            try fm.createDirectory(at: assetsFolder, withIntermediateDirectories: true)
        }

        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoWallpaperError.noTrack
        }
        let (preferredTransform, naturalSize, nominalFrameRate) =
            try await track.load(.preferredTransform, .naturalSize, .nominalFrameRate)
        let size = naturalSize.applying(preferredTransform)
        let width = Int(abs(size.width))
        let height = Int(abs(size.height))
        let fps = nominalFrameRate
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        let totalFrames = Int(fps * Float(duration))
        let animDur = totalFrames > 0 ? Double(totalFrames) / Double(fps) : duration

        var camlData = """
<?xml version="1.0" encoding="UTF-8"?>

<caml xmlns="http://www.apple.com/CoreAnimation/1.0">
<CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" hidden="0" name="_FLOATING" position="\(width / 2) \(height / 2)">
<sublayers>
<CATransformLayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" allowsHitTesting="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="Chip" position="\(width / 2) \(height / 2)">
<sublayers>
<CALayer allowsEdgeAntialiasing="1" allowsGroupOpacity="1" bounds="0 0 \(width) \(height)" contentsFormat="RGBA8" cornerCurve="circular" name="CALayer1" position="\(width / 2) \(height / 2)">
<contents type="CGImage" src="assets/0.jpg"/>
<animations>
<animation type="CAKeyframeAnimation" calculationMode="linear" keyPath="contents" beginTime="1e-100" duration="\(animDur)" removedOnCompletion="0" repeatCount="inf" repeatDuration="0" speed="1" timeOffset="0" autoreverses="\(autoReverses ? 1 : 0)">
<values>\n
"""

        do {
            let reader = try AVAssetReader(asset: asset)
            let readerOutput = AVAssetReaderTrackOutput(
                track: track,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)])
            reader.add(readerOutput)
            reader.startReading()

            let context = CIContext()
            var frameCount = 0
            while let sampleBuffer = readerOutput.copyNextSampleBuffer(),
                  let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                try? autoreleasepool {
                    let name = "\(frameCount).jpg"
                    let ciImage = CIImage(cvPixelBuffer: imageBuffer).transformed(by: preferredTransform)
                    if let cgImage = context.createCGImage(ciImage, from: ciImage.extent),
                       let img = cgImage.jpg {
                        try img.write(to: assetsFolder.appendingPathComponent(name))
                        camlData += "\t\t\t<CGImage src=\"assets/\(name)\"/>\n"
                        frameCount += 1
                    }
                }
            }
            log("extracted \(frameCount) frame(s) at \(width)x\(height)")
        } catch {
            log("error reading asset: \(error.localizedDescription)")
        }

        camlData += """
        </values>
        </animation>
      </animations>
    </CALayer>
  </sublayers>
    </CATransformLayer>
  </sublayers>
  <states>
    <LKState name="Locked">
  <elements/>
    </LKState>
    <LKState name="Unlock">
  <elements/>
    </LKState>
    <LKState name="Sleep">
  <elements/>
    </LKState>
  </states>
  <stateTransitions>
    <LKStateTransition fromState="*" toState="Unlock">
  <elements/>
    </LKStateTransition>
    <LKStateTransition fromState="Unlock" toState="*">
  <elements/>
    </LKStateTransition>
    <LKStateTransition fromState="*" toState="Locked">
  <elements/>
    </LKStateTransition>
    <LKStateTransition fromState="Locked" toState="*">
  <elements/>
    </LKStateTransition>
    <LKStateTransition fromState="*" toState="Sleep">
  <elements/>
    </LKStateTransition>
    <LKStateTransition fromState="Sleep" toState="*">
  <elements/>
    </LKStateTransition>
  </stateTransitions>
</CALayer>
</caml>
"""
        guard let caData = camlData.data(using: .utf8) else { throw URLError(.unknown) }
        try caData.write(to: coreAnimDir.appendingPathComponent("main.caml"))

        let indexXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>assetManifest</key>
            <string>assetManifest.caml</string>
            <key>documentHeight</key>
            <real>\(height)</real>
            <key>documentResizesToView</key>
            <true/>
            <key>documentWidth</key>
            <real>\(width)</real>
            <key>dynamicGuidesEnabled</key>
            <true/>
            <key>geometryFlipped</key>
            <false/>
            <key>guidesEnabled</key>
            <true/>
            <key>interactiveMouseEventsEnabled</key>
            <true/>
            <key>interactiveShowsCursor</key>
            <true/>
            <key>interactiveTouchEventsEnabled</key>
            <false/>
            <key>loopEnd</key>
            <real>0.0</real>
            <key>loopStart</key>
            <real>0.0</real>
            <key>loopingEnabled</key>
            <false/>
            <key>multitouchDisablesMouse</key>
            <false/>
            <key>multitouchEnabled</key>
            <false/>
            <key>presentationMouseEventsEnabled</key>
            <true/>
            <key>presentationShowsCursor</key>
            <true/>
            <key>presentationTouchEventsEnabled</key>
            <false/>
            <key>rootDocument</key>
            <string>main.caml</string>
            <key>savesWindowFrame</key>
            <false/>
            <key>scalesToFitInPlayer</key>
            <true/>
            <key>showsTouches</key>
            <true/>
            <key>snappingEnabled</key>
            <true/>
            <key>timelineMarkers</key>
            <string>[(null)]</string>
            <key>touchesColor</key>
            <string>1 1 0 0.8</string>
            <key>unitsInPixelsInPlayer</key>
            <true/>
        </dict>
        </plist>
        """
        guard let xmlData = indexXML.data(using: .utf8) else { throw URLError(.unknown) }
        try xmlData.write(to: coreAnimDir.appendingPathComponent("index.xml", conformingTo: .xml))

        return descriptor
    }
}
