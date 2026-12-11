// M7C10: replaces 3105's ContainerStore (MobileHouseArrest, bad_query and
// the kernel exploit) with the two calls the Patch and Wallpaper code makes,
// answered by WQ Files: the LaunchServices database finds the container and
// worse_query (wq_grant, through M7CAccess) opens it. This is the only way
// the 3105 code reaches another app's data.
// GPL-3.0-or-later.

import Foundation

enum ContainerStore {
    /// The data container of an installed app, opened for reading and
    /// writing; nil when the app isn't installed or worse_query refuses it.
    static func resolveAppContainerPath(bundleID: String) -> String? {
        guard (try? PatchPathValidator.canonicalBundleIdentifier(bundleID)) == bundleID else {
            return nil
        }
        guard let path = m7c_app_data_container(bundleID) else {
            log("container: no data container for \(bundleID)")
            return nil
        }
        guard m7c_grant(path) else {
            log("container: worse_query could not open \(bundleID)")
            return nil
        }
        return canonical(path)
    }

    static func isApplicationContainerPath(_ path: String) -> Bool {
        m7c_is_app_data_container(path)
    }

    private static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
