//
//  M7CHost.h
//  M7C10
//
//  Screens made in Swift (M7CHost.swift) and shown by WQ Files' UIKit code.
//
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface M7CHost : NSObject
// Patches (.3105) and imported wallpaper packages (.tendies).
+ (UIViewController *)patchController;
// PosterBoard access check, wallpaper install and reset.
+ (UIViewController *)wallpaperController;
// Import, apply and restore phone keypad themes.
+ (UIViewController *)dialerThemeController;
// MobileGestalt, CacheExtra, Config Tweaks and NeoSpring Respring.
+ (UIViewController *)tweaksController;
// AirLift tools (Apple Wallet, Call Recording Silence, Feature Flags) with pluggable pairing.
+ (UIViewController *)airliftController;
// Create, store and export an on-device RemotePairing file (iOS 27+).
+ (UIViewController *)pairingController;
// Samae system toolbox (custom icons, status bar, badges, video/lock wallpapers, prefs, ScreenTime, etc.).
+ (UIViewController *)toolboxController;
// CarCanvas CarPlay wallpaper replacement, lock protection, crop and backups.
+ (UIViewController *)carplayController;
// Jailed interactive terminal with UNIX & sandbox-escaped file commands.
+ (UIViewController *)terminalController;
// Live iOS process list and MetricMeasurement telemetry.
+ (UIViewController *)processesController;
// Read-only tools using the Files picker and on-device status APIs.
+ (UIViewController *)pickedFolderController;
+ (UIViewController *)deviceSummaryController;
// Register the user-initiated continued-processing task during app launch.
+ (void)registerPairingBackgroundTask;
// What M7C10 is made of, with credits.
+ (UIViewController *)aboutController;
// A .3105 or .tendies file opened with M7C10: the screen to show and, when a
// wallpaper package was refused, why (on the main thread).
+ (void)openIncomingFile:(NSURL *)url
              completion:(void (^)(UIViewController *screen, NSString *_Nullable refusal))completion;
@end

NS_ASSUME_NONNULL_END
