//
//  M7CAccess.m
//  M7C10
//
//  GPL-3.0-or-later.
//

#import "M7CAccess.h"
#import <TargetConditionals.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/getsect.h>
#import <objc/message.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/utsname.h>
#import <errno.h>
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

static NSString *_Nullable (^m7c_container_fallback)(NSString *);
static NSString *(^m7c_backend_provider)(void);
static NSArray<NSDictionary<NSString *, NSString *> *> *(^m7c_apps_provider)(void);

void m7c_set_app_container_fallback(NSString *_Nullable (^resolver)(NSString *))
{
    m7c_container_fallback = [resolver copy];
}

void m7c_set_access_backend_provider(NSString *(^provider)(void))
{
    m7c_backend_provider = [provider copy];
}

NSString *m7c_access_backend_name(void)
{
    return m7c_backend_provider ? m7c_backend_provider() : @"worse_query";
}

void m7c_set_installed_apps_provider(NSArray<NSDictionary<NSString *, NSString *> *> *(^provider)(void))
{
    m7c_apps_provider = [provider copy];
}

NSArray<NSDictionary<NSString *, NSString *> *> *m7c_installed_apps(void)
{
    if (m7c_apps_provider) return m7c_apps_provider() ?: @[];
    if (!wq_display_names_loaded()) wq_load_display_names();
    NSArray<NSString *> *paths = wq_ls_container_paths(nil) ?: @[];
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *path in paths) {
        if (!m7c_is_app_data_container(path)) continue;
        NSString *bid = wq_bundle_id_for_container(path) ?: wq_container_label(path);
        if (!bid.length || [seen containsObject:bid]) continue;
        [seen addObject:bid];
        [out addObject:@{
            @"bundleID": bid,
            @"name": bid.pathExtension.length ? bid : bid,
            @"containerPath": path,
            @"bundlePath": @"",
        }];
    }
    return [out copy];
}

BOOL m7c_file_is_locked(NSString *path, BOOL *locked, NSString *_Nullable *_Nullable error)
{
    if (locked) *locked = NO;
    if (error) *error = nil;
    const char *fsPath = path.fileSystemRepresentation;
    if (!fsPath || !path.length) {
        if (error) *error = @"Empty path";
        return NO;
    }
    struct stat st;
    if (lstat(fsPath, &st) != 0) {
        if (error) *error = @(strerror(errno));
        return NO;
    }
    if (locked) *locked = (st.st_flags & UF_IMMUTABLE) != 0;
    return YES;
}

BOOL m7c_set_file_locked(NSString *path, BOOL locked, NSString *_Nullable *_Nullable error)
{
    if (error) *error = nil;
    const char *fsPath = path.fileSystemRepresentation;
    if (!fsPath || !path.length) {
        if (error) *error = @"Empty path";
        return NO;
    }
    struct stat st;
    if (lstat(fsPath, &st) != 0) {
        if (error) *error = @(strerror(errno));
        return NO;
    }
    if (!S_ISREG(st.st_mode)) {
        if (error) *error = @"Not a regular file";
        return NO;
    }
    uint32_t nextFlags = locked ? (st.st_flags | UF_IMMUTABLE) : (st.st_flags & ~(uint32_t)UF_IMMUTABLE);
    if (chflags(fsPath, nextFlags) != 0) {
        if (error) *error = @(strerror(errno));
        return NO;
    }
    if (lstat(fsPath, &st) != 0 || (((st.st_flags & UF_IMMUTABLE) != 0) != locked)) {
        if (error) *error = @"Lock state verification failed";
        return NO;
    }
    return YES;
}

NSString *m7c_device_machine(void)
{
    struct utsname u;
    if (uname(&u) == 0 && u.machine[0] != '\0') {
        return @(u.machine);
    }
    return @"Unknown";
}

#if TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR
static NSData *_Nullable m7c_copy_macho_section(const struct mach_header_64 *header,
                                                 intptr_t slide,
                                                 const char *segmentName,
                                                 const char *sectionName,
                                                 uint64_t *_Nullable outAddress)
{
    (void)slide;
    if (!header || !segmentName || !sectionName) return nil;
    unsigned long size = 0;
    const uint8_t *start = getsectiondata(header, segmentName, sectionName, &size);
    if (!start || size == 0 || (uint64_t)size > 32ULL * 1024ULL * 1024ULL) return nil;
    if (outAddress) *outAddress = (uint64_t)(uintptr_t)start;
    return [NSData dataWithBytes:start length:(NSUInteger)size];
}
#endif

NSDictionary<NSString *, id> *_Nullable m7c_copy_mobilegestalt_image(void)
{
#if TARGET_OS_IPHONE && !TARGET_OS_SIMULATOR
    static NSDictionary<NSString *, id> *cachedImage = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *dylibPath = "/usr/lib/libMobileGestalt.dylib";
        if (dlopen(dylibPath, RTLD_LAZY | RTLD_LOCAL) == NULL) return;
        uint32_t imageCount = _dyld_image_count();
        for (uint32_t i = 0; i < imageCount; i++) {
            const char *imageName = _dyld_get_image_name(i);
            if (!imageName || strcmp(imageName, dylibPath) != 0) continue;
            const struct mach_header_64 *header = (const struct mach_header_64 *)_dyld_get_image_header(i);
            if (!header || header->magic != MH_MAGIC_64) return;
            intptr_t slide = _dyld_get_image_vmaddr_slide(i);
            uint64_t stringAddress = 0;
            NSData *strings = m7c_copy_macho_section(header, slide, "__TEXT", "__cstring", &stringAddress);
            if (!strings) return;
            NSMutableArray<NSData *> *constants = [NSMutableArray array];
            const char *segments[] = { "__AUTH_CONST", "__DATA_CONST", "__DATA" };
            for (size_t idx = 0; idx < sizeof(segments) / sizeof(segments[0]); idx++) {
                NSData *sec = m7c_copy_macho_section(header, slide, segments[idx], "__const", NULL);
                if (sec) [constants addObject:sec];
            }
            if (constants.count > 0) {
                cachedImage = @{
                    @"strings": strings,
                    @"stringAddress": @(stringAddress),
                    @"constants": [constants copy]
                };
            }
            return;
        }
    });
    return cachedImage;
#else
    return nil;
#endif
}

NSString *m7c_app_data_container(NSString *bundleID)
{
    if (bundleID.length == 0) return nil;
    // The database of installed apps lists every app's data container. WQ
    // Files usually has it loaded already; this runs off the main thread.
    if (!wq_display_names_loaded()) wq_load_display_names();
    NSArray<NSString *> *paths = wq_ls_container_paths(nil);
    if (paths) {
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
    }
    if (m7c_container_fallback) {
        NSString *fallback = m7c_container_fallback(bundleID);
        if (fallback.length && m7c_is_app_data_container(fallback)) return fallback;
    }
    if (!paths) {
        wq_log(@"m7c: the app database could not be read; open Apps once and try again");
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
