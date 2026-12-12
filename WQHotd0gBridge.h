//
//  WQHotd0gBridge.h
//  M7C10
//
//  Sandbox escape backend based on lostfnm/hotd0g (iOS 15.0 - 27.3 RC),
//  chaining siriactionsd (com.apple.siri.VoiceShortcuts.xpc) with
//  PhotosFileProvider traversal and LocalStorage fid=<inode> grants.
//
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Synchronous check (probes VoiceShortcuts XPC once off the main thread).
BOOL wq_hotd0g_is_available(void);
// Lock-free cached availability for UI/main-thread callers (never blocks).
BOOL wq_hotd0g_cached_available(void);
// Human-readable diagnostic string describing hotd0g connection / carrier / probe state.
NSString *wq_hotd0g_status_summary(void);
BOOL wq_hotd0g_grant_path(NSString *path);
NSArray<NSString *> *_Nullable wq_hotd0g_enumerate_dir(NSString *basePath);
NSString *_Nullable wq_hotd0g_app_data_container(NSString *bundleID);

NS_ASSUME_NONNULL_END
