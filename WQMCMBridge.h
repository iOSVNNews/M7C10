//
//  WQMCMBridge.h
//  M7C10
//
//  Dual-backend MobileHouseArrest / ContainerManager lease bridge (from
//  FilzaSlop's MCMBridge & MCMFilzaIntegration) used automatically when the
//  app is signed with the com.apple.mobile.MobileHouseArrest identity.
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// YES when the running binary's signing identifier is
// com.apple.mobile.MobileHouseArrest.
BOOL wq_mcm_is_mobile_house_arrest(void);

// Activates a ContainerManager sandbox lease covering `path` when running as
// MobileHouseArrest. Returns YES when the lease succeeds and opens `path`.
BOOL wq_mcm_grant_path(NSString *path);

// Direct class-2 lookup and activation for an installed app bundle ID.
NSString *_Nullable wq_mcm_app_data_container(NSString *bundleID);

// Enumerates and activates container root paths under a supported container
// parent (Application, AppGroup, PluginKitPlugin, VPNPlugin, InternalDaemon,
// System). Returns nil when `basePath` is not a ContainerManager root or MHA
// is inactive.
NSArray<NSString *> *_Nullable wq_mcm_enumerate_containers(NSString *basePath);

// Activates and returns the LaunchServices store (.csstore) path via
// com.apple.lsd (class 10) when running as MobileHouseArrest.
NSString *_Nullable wq_mcm_find_ls_store(void);

NS_ASSUME_NONNULL_END
