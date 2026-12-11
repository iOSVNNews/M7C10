//
//  M7CAccess.m
//  M7C10
//
//  GPL-3.0-or-later.
//

#import "M7CAccess.h"
#import <objc/message.h>
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import "WQLocalization.h"

static NSString *const M7CAppDataRoot = @"/var/mobile/Containers/Data/Application/";

BOOL m7c_grant(NSString *path)
{
    if (path.length == 0 || ![path hasPrefix:@"/"]) return NO;
    return wq_grant(path);
}

BOOL m7c_is_app_data_container(NSString *path)
{
    if (path.length == 0) return NO;
    NSString *p = path.stringByStandardizingPath;
    if ([p hasPrefix:@"/private/"]) p = [p substringFromIndex:8];
    if (![p hasPrefix:M7CAppDataRoot]) return NO;
    NSString *rest = [p substringFromIndex:M7CAppDataRoot.length];
    if (rest.length == 0 || [rest containsString:@"/"]) return NO;
    return [[NSUUID alloc] initWithUUIDString:rest] != nil;
}

NSString *m7c_app_data_container(NSString *bundleID)
{
    if (bundleID.length == 0) return nil;
    // The database of installed apps lists every app's data container. WQ
    // Files usually has it loaded already; this runs off the main thread.
    if (!wq_display_names_loaded()) wq_load_display_names();
    NSArray<NSString *> *paths = wq_ls_container_paths(nil);
    if (!paths) {
        wq_log(@"m7c: the app database could not be read; open Apps once and try again");
        return nil;
    }
    NSMutableArray<NSString *> *unlabeled = [NSMutableArray array];
    for (NSString *path in paths) {
        if (!m7c_is_app_data_container(path)) continue;
        NSString *identifier = wq_bundle_id_for_container(path);
        if ([identifier isEqualToString:bundleID]) return path;
        if (!identifier) [unlabeled addObject:path];
    }
    // Containers the database doesn't name: ask the container itself.
    for (NSString *path in unlabeled) {
        if ([wq_container_label(path) isEqualToString:bundleID]) return path;
    }
    return nil;
}

// From 3105 (helpers/AppIconHelper.m, openApplicationForBundleID), GPL-3.0.
BOOL m7c_open_application(NSString *bundleID)
{
    if (bundleID.length == 0) return NO;
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defaultWorkspace = NSSelectorFromString(@"defaultWorkspace");
    if (!workspaceClass || ![workspaceClass respondsToSelector:defaultWorkspace]) return NO;
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultWorkspace);
    SEL open = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (!workspace || ![workspace respondsToSelector:open]) return NO;
    return ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, open, bundleID);
}

void m7c_log(NSString *message)
{
    wq_log(@"%@", message);
}

NSString *m7c_language_code(void)
{
    NSString *language = WQLanguageInUse();
    if ([language hasPrefix:@"vi"]) return @"vi";
    if ([language hasPrefix:@"zh"]) return @"zh-Hans";
    return @"en";
}

NSString *m7c_localized(NSString *key)
{
    static NSString *const missing = @"\x01m7c-missing\x01";
    for (NSString *code in @[m7c_language_code(), @"en"]) {
        NSString *path = [NSBundle.mainBundle pathForResource:code ofType:@"lproj"];
        NSBundle *bundle = path ? [NSBundle bundleWithPath:path] : nil;
        NSString *value = [bundle localizedStringForKey:key value:missing table:@"M7C3105"];
        if (value && ![value isEqualToString:missing]) return value;
    }
    return key;
}

static void (^m7c_folder_handler)(NSString *);
static void (^m7c_log_handler)(void);

void m7c_set_open_folder_handler(void (^handler)(NSString *))
{
    m7c_folder_handler = [handler copy];
}

void m7c_set_open_log_handler(void (^handler)(void))
{
    m7c_log_handler = [handler copy];
}

void m7c_open_folder(NSString *path)
{
    void (^handler)(NSString *) = m7c_folder_handler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{ handler(path); });
}

void m7c_open_log(void)
{
    void (^handler)(void) = m7c_log_handler;
    if (!handler) return;
    dispatch_async(dispatch_get_main_queue(), ^{ handler(); });
}
