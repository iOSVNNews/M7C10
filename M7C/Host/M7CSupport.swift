// M7C10: the parts of 3105's helpers/Utils.swift that the Patch and
// Wallpaper code uses, without the kernel-exploit status, the update checker
// or the hidden "display identity" link. Log lines go to WQ Files' Log.
// GPL-3.0-or-later.

import Foundation

func log(_ msg: String) {
    m7c_log("[patch] " + msg)
}

/// 3105's openApplicationForBundleID (helpers/AppIconHelper.m), now in M7CAccess.
@discardableResult
func openApplicationForBundleID(_ bundleID: String) -> Bool {
    m7c_open_application(bundleID)
}

enum AppInfo {
    static var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    static var osBuild: String {
        var size: size_t = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else {
            return "Unknown"
        }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &value, &size, nil, 0) == 0 else {
            return "Unknown"
        }
        return String(cString: value)
    }
}
