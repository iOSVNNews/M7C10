//
//  M7CAccess.h
//  M7C10
//
//  The single gate used by Patch, Wallpaper and M7C10's Dialer Theme feature
//  for paths outside this app. Patch containers come from LaunchServices;
//  other features validate their fixed target paths before granting access.
//  There is no second way in (no bad_query, no kernel exploit).
//
//  Foundation types only: this header is the Swift bridging header of the
//  M7C3105 module.
//
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Opens `path` (an existing folder or file) for this app with worse_query.
// NO for an empty or relative path, or when the grant fails.
BOOL m7c_grant(NSString *path);

// The data container (/private/var/mobile/Containers/Data/Application/<UUID>)
// of the installed app `bundleID`, or nil when it is unknown.
NSString *_Nullable m7c_app_data_container(NSString *bundleID);

// Whether `path` is exactly an app data container (with or without /private).
BOOL m7c_is_app_data_container(NSString *path);

// Opens an installed app (3105 opens PosterBoard after a wallpaper change so
// it reloads). NO when iOS refuses.
BOOL m7c_open_application(NSString *bundleID);

// A line in WQ Files' Log.
void m7c_log(NSString *message);

// "vi", "zh-Hans" or "en": the language WQ Files shows its screens in.
NSString *m7c_language_code(void);

// A string from the M7C3105 table in that language (English when missing).
NSString *m7c_localized(NSString *key);

// The screens from 3105 ask WQ Files to open a folder or the Log; whoever
// presents them sets what that does.
void m7c_set_open_folder_handler(void (^_Nullable handler)(NSString *path));
void m7c_set_open_log_handler(void (^_Nullable handler)(void));
void m7c_open_folder(NSString *path);
void m7c_open_log(void);

NS_ASSUME_NONNULL_END
