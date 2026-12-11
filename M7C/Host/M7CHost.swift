// M7C10: hands the screens taken from 3105 to WQ Files' UIKit code
// (declared for Objective-C in M7CHost.h).
// GPL-3.0-or-later.

import SwiftUI
import UIKit

private final class ControllerBox {
    weak var controller: UIViewController?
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

    @MainActor
    @objc public static func wallpaperController() -> UIViewController {
        host { close in
            WallpaperLabView(onOpenSettings: close, onOpenLogs: { m7c_open_log() })
        }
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
        let root = make(close).environment(\.appLanguage, AppLanguage.current)
        let controller = UIHostingController(rootView: root)
        controller.modalPresentationStyle = .fullScreen
        box.controller = controller
        return controller
    }
}
