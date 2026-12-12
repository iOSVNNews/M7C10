//
//  RespringHelper.swift
//  M7C10
//
//  NeoSpring implementation (adapted from EnsWilde, credit @neonmodder123 & @skadz108).
//  GPL-3.0-or-later.
//

#if canImport(UIKit) && canImport(WebKit)
import Foundation
import UIKit
import WebKit

enum RespringHelper {
    private static let neospringHTML = """
    <!DOCTYPE html>
    <html>
      <body>
        <iframe id="frame" srcdoc="" sandbox="allow-forms allow-modals allow-orientation-lock allow-pointer-lock allow-popups allow-presentation allow-scripts"></iframe>
        <script>
          const frame = document.getElementById('frame');
          frame.srcdoc = `
            <html><body><script>
              const container = document.createElement('div');
              container.style.cssText = 'perspective: 1px; perspective-origin: 9999999% 9999999%;';
              document.body.appendChild(container);
              for (let i = 0; i < 500; i++) {
                const d = document.createElement('div');
                d.style.cssText = 'position: absolute; width: 100vw; height: 100vh; backdrop-filter: blur(100px); -webkit-backdrop-filter: blur(100px); transform: translate3d(100000px, 100000px, ' + i + 'px) rotateY(90deg);';
                container.appendChild(d);
              }
              setInterval(() => {
                navigator.share({ title: 'R', text: 'R'.repeat(100000) }).catch(() => {});
                const x = new Uint8Array(1024 * 1024 * 10);
                crypto.getRandomValues(x);
              }, 0);
            <\\/script></body></html>
          `;
        </script>
      </body>
    </html>
    """

    @MainActor
    static func triggerNeoSpring() {
        guard let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first,
              let window = windowScene.windows.first(where: { $0.isKeyWindow })
                ?? windowScene.windows.first else {
            m7c_log("respring: no active window")
            return
        }
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: window.bounds, configuration: config)
        webView.isOpaque = true
        webView.backgroundColor = .black
        window.addSubview(webView)
        webView.loadHTMLString(neospringHTML, baseURL: nil)
        m7c_log("respring: NeoSpring triggered")
    }

    static func respringBestAvailable(completion: (() -> Void)? = nil) {
        DispatchQueue.global(qos: .userInitiated).async {
            let airliftOK = (try? AirliftTransportManager.shared.respringDevice { line in m7c_log(line) }) ?? false
            DispatchQueue.main.async {
                completion?()
                if !airliftOK {
                    triggerNeoSpring()
                }
            }
        }
    }
}
#endif
