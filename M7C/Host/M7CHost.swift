// M7C10: hands its Swift screens to WQ Files' UIKit code
// (declared for Objective-C in M7CHost.h).
// GPL-3.0-or-later.

import SwiftUI
import UIKit

private final class ControllerBox {
    weak var controller: UIViewController?
}

@MainActor
private final class M7CLanguageObserver: ObservableObject {
    @Published var language: AppLanguage = .current
    private var token: NSObjectProtocol?

    init() {
        token = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("WQLanguageDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.language = .current
            }
        }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}

private struct M7CLanguageContainer<Content: View>: View {
    @StateObject private var observer = M7CLanguageObserver()
    let content: Content

    var body: some View {
        content
            .environment(\.appLanguage, observer.language)
    }
}

@objc(M7CHost)
public final class M7CHost: NSObject {
    // One store for the app's lifetime, like 3105's App.swift.
    @MainActor private static var patchStore: PatchProjectStore?
    @MainActor private static var draftCoordinator: PatchDraftCoordinator?

    @MainActor
    @objc public static func patchController() -> UIViewController {
        let store = patchStore ?? PatchProjectStore()
        patchStore = store
        let drafts = draftCoordinator ?? PatchDraftCoordinator()
        draftCoordinator = drafts
        return host { close in
            PatchProjectsView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
                .environmentObject(store)
                .environmentObject(drafts)
        }
    }

    /// A .3105 or .tendies file opened with M7C10 (share sheet, Files app).
    /// A patch goes to the Patch screen's import; a wallpaper package is
    /// checked and staged first. `completion` gets the screen to show and,
    /// when a wallpaper package was refused, why.
    @MainActor
    @objc public static func openIncomingFile(
        _ url: URL,
        completion: @escaping (UIViewController, String?) -> Void
    ) {
        if url.pathExtension.lowercased() == "3105" {
            let controller = patchController()
            if let data = try? PatchProjectLibrary.readExternalPackage(at: url) {
                draftCoordinator?.presentImportData(data)
            } else {
                draftCoordinator?.presentImport(url)
            }
            completion(controller, nil)
            return
        }
        if url.scheme?.lowercased() == PatchImportRoute.urlScheme {
            let controller = patchController()
            draftCoordinator?.presentImport(url)
            completion(controller, nil)
            return
        }
        let language = AppLanguage.current
        DispatchQueue.global(qos: .userInitiated).async {
            var refusal: String?
            do {
                _ = try WallpaperPackageStore.importPackage(from: url)
                log("wallpaper: staged \(url.lastPathComponent) opened from another app")
            } catch {
                let key = (error as? WallpaperLabError)?.localizationKey ?? "wallpaper.error.unknown"
                refusal = language.text(key)
                log("wallpaper: refused \(url.lastPathComponent) opened from another app")
            }
            let message = refusal
            Task { @MainActor in
                completion(patchController(), message)
            }
        }
    }

    @MainActor
    @objc public static func wallpaperController() -> UIViewController {
        host { close in
            WallpaperLabView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func dialerThemeController() -> UIViewController {
        host { close in
            DialerThemeView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func tweaksController() -> UIViewController {
        host { close in
            SystemTweaksView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func airliftController() -> UIViewController {
        host { close in
            AirLiftTweaksView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func pairingController() -> UIViewController {
        host { close in
            PairingFileView(onClose: close)
        }
    }

    @MainActor
    @objc public static func toolboxController() -> UIViewController {
        host { close in
            SamaeToolboxView(onClose: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func carplayController() -> UIViewController {
        host { close in
            CarCanvasRootView(embedded: false, onClose: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func terminalController() -> UIViewController {
        host { close in
            M7CTerminalHostView(onClose: close, onOpenLogs: { m7c_open_log() })
        }
    }

    @MainActor
    @objc public static func processesController() -> UIViewController {
        host { close in
            ProcessMonitorView(embedded: false, onClose: close)
        }
    }

    @MainActor
    @objc public static func pickedFolderController() -> UIViewController {
        host { close in PickedFolderView(onClose: close) }
    }

    @MainActor
    @objc public static func deviceSummaryController() -> UIViewController {
        host { close in DeviceSummaryView(onClose: close) }
    }

    @MainActor
    @objc public static func registerPairingBackgroundTask() {
        M7CPairingController.shared.registerBackgroundTask()
    }

    @MainActor
    @objc public static func aboutController() -> UIViewController {
        host { close in
            M7CAboutView(onClose: close)
        }
    }

    @MainActor
    private static func host<Content: View>(
        _ make: (@escaping () -> Void) -> Content
    ) -> UIViewController {
        let box = ControllerBox()
        let close: () -> Void = {
            DispatchQueue.main.async { box.controller?.dismiss(animated: true) }
        }
        let root = M7CLanguageContainer(content: make(close))
            .font(.m7c(.body))
            .tint(AppTheme.accent)
            .preferredColorScheme(.dark)
        let controller = UIHostingController(rootView: root)
        controller.modalPresentationStyle = .fullScreen
        box.controller = controller
        return controller
    }
}
