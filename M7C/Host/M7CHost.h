//
//  M7CHost.h
//  M7C10
//
//  The screens taken from 3105, made in Swift (M7CHost.swift) and shown by
//  WQ Files' UIKit screens.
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
// What M7C10 is made of, with credits.
+ (UIViewController *)aboutController;
@end

NS_ASSUME_NONNULL_END
