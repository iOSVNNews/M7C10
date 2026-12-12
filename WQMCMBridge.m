//
//  WQMCMBridge.m
//  M7C10
//
//  Dual-backend MobileHouseArrest / ContainerManager lease bridge (adapted
//  from 0xjohnnydev/FilzaSlop MCMBridge.m and MCMFilzaIntegration.m).
//  GPL-3.0-or-later.
//

#import "WQMCMBridge.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <objc/message.h>
#import <stdlib.h>
#import <sys/stat.h>
#import <unistd.h>
#import <xpc/xpc.h>

typedef CFTypeRef WQMCMTaskRef;
extern WQMCMTaskRef SecTaskCreateFromSelf(CFAllocatorRef _Nullable allocator);
extern CFStringRef _Nullable SecTaskCopySigningIdentifier(WQMCMTaskRef task, CFErrorRef _Nullable * _Nullable error);

typedef void *(*WQMCMQueryCreate)(void);
typedef void (*WQMCMQuerySetU64)(void *, uint64_t);
typedef void (*WQMCMQuerySetXPC)(void *, xpc_object_t);
typedef void (*WQMCMQuerySetCString)(void *, const char *);
typedef void *(*WQMCMQueryGetPointer)(void *);
typedef bool (*WQMCMQueryIterate)(void *, bool (^)(void *));
typedef void (*WQMCMQueryFree)(void *);
typedef const char *(*WQMCMObjectGetPath)(void *);
typedef const char *(*WQMCMObjectGetIdentifier)(void *);
typedef void *(*WQMCMObjectCopy)(void *);
typedef char *(*WQMCMObjectCopyToken)(void *);
typedef bool (*WQMCMObjectActivate)(void *, bool);
typedef void (*WQMCMObjectFree)(void *);

typedef struct {
    void *handle;
    WQMCMQueryCreate queryCreate;
    WQMCMQuerySetU64 querySetClass;
    WQMCMQuerySetXPC querySetIdentifiers;
    WQMCMQuerySetXPC querySetGroupIdentifiers;
    WQMCMQuerySetU64 querySetFlags;
    WQMCMQuerySetU64 querySetPart;
    WQMCMQuerySetCString querySetPartDomain;
    WQMCMQueryGetPointer queryGetSingle;
    WQMCMQueryIterate queryIterate;
    WQMCMQueryFree queryFree;
    WQMCMObjectGetPath objectGetPath;
    WQMCMObjectGetIdentifier objectGetIdentifier;
    WQMCMObjectCopy objectCopy;
    WQMCMObjectCopyToken objectCopyToken;
    WQMCMObjectActivate objectActivate;
    WQMCMObjectFree objectFree;
} WQMCMAPI;

static NSString *const kWQMCMRequiredSigningID = @"com.apple.mobile.MobileHouseArrest";
static const uint64_t kWQMCMFlags = 0x900000000ULL;
static const uint64_t kWQMCMReadWritePartFlags = 0x8100000000ULL;
static const uint64_t kWQMCMMetadataFlags = 0x100000000ULL;

static WQMCMAPI *wq_mcm_api(void)
{
    static WQMCMAPI api;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        api.handle = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
        void *h = api.handle ?: RTLD_DEFAULT;
#define LOAD(field, sym) api.field = (__typeof(api.field))dlsym(h, sym)
        LOAD(queryCreate, "container_query_create");
        LOAD(querySetClass, "container_query_set_class");
        LOAD(querySetIdentifiers, "container_query_set_identifiers");
        LOAD(querySetGroupIdentifiers, "container_query_set_group_identifiers");
        LOAD(querySetFlags, "container_query_operation_set_flags");
        LOAD(querySetPart, "container_query_operation_set_part");
        LOAD(querySetPartDomain, "container_query_operation_set_part_domain");
        LOAD(queryGetSingle, "container_query_get_single_result");
        LOAD(queryIterate, "container_query_iterate_results_sync");
        LOAD(queryFree, "container_query_free");
        LOAD(objectGetPath, "container_object_get_path");
        LOAD(objectGetIdentifier, "container_object_get_identifier");
        LOAD(objectCopy, "container_object_copy");
        LOAD(objectCopyToken, "container_copy_sandbox_token");
        LOAD(objectActivate, "container_object_sandbox_extension_activate");
        LOAD(objectFree, "container_object_free");
#undef LOAD
    });
    return &api;
}

static BOOL wq_mcm_api_available(void)
{
    WQMCMAPI *api = wq_mcm_api();
    return api->queryCreate && api->querySetClass && api->querySetIdentifiers &&
        api->querySetGroupIdentifiers && api->querySetFlags && api->queryGetSingle &&
        api->queryFree && api->objectGetPath && api->objectCopy &&
        api->objectCopyToken && api->objectActivate && api->objectFree;
}

BOOL wq_mcm_is_mobile_house_arrest(void)
{
    static BOOL isMHA = NO;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        WQMCMTaskRef task = SecTaskCreateFromSelf(kCFAllocatorDefault);
        if (!task) return;
        CFErrorRef err = NULL;
        CFStringRef ident = SecTaskCopySigningIdentifier(task, &err);
        if (ident) {
            isMHA = [(__bridge NSString *)ident isEqualToString:kWQMCMRequiredSigningID];
            CFRelease(ident);
        }
        if (err) CFRelease(err);
        CFRelease(task);
        if (isMHA) {
            wq_log(@"access: MobileHouseArrest identity detected; dual ContainerManager backend active");
        }
    });
    return isMHA;
}

static NSString *wq_mcm_norm(NSString *path)
{
    NSString *p = path.stringByStandardizingPath;
    if ([p isEqualToString:@"/var"] || [p hasPrefix:@"/var/"]) {
        p = [@"/private" stringByAppendingString:p];
    }
    return p;
}

static BOOL wq_mcm_safe_identifier(NSString *identifier)
{
    if (identifier.length == 0 || identifier.length > 255) return NO;
    static NSCharacterSet *disallowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        disallowed = [NSCharacterSet characterSetWithCharactersInString:
            @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_"].invertedSet;
    });
    return [identifier rangeOfCharacterFromSet:disallowed].location == NSNotFound &&
        ![identifier isEqualToString:@"."] && ![identifier isEqualToString:@".."];
}

@interface WQMCMLease : NSObject {
@public
    void *_query;
    void *_activation;
}
@property (nonatomic, copy) NSString *rootPath;
@property (nonatomic, assign) BOOL activated;
@end

@implementation WQMCMLease
- (void)dealloc
{
    WQMCMAPI *api = wq_mcm_api();
    if (_activation && api->objectFree) { api->objectFree(_activation); _activation = NULL; }
    if (_query && api->queryFree) { api->queryFree(_query); _query = NULL; }
}
@end

static NSMutableDictionary<NSString *, WQMCMLease *> *gMCMLeases;
static NSLock *gMCMLock;
static NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSString *> *> *gMCMPathToID;

static void wq_mcm_ensure_state(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gMCMLeases = [NSMutableDictionary new];
        gMCMLock = [NSLock new];
        gMCMPathToID = [NSMutableDictionary new];
    });
}

static NSString *wq_mcm_activate(uint64_t containerClass, NSString *identifier, BOOL group,
                                 uint64_t part, NSString *partDomain, uint64_t flags)
{
    if (!wq_mcm_is_mobile_house_arrest() || !wq_mcm_api_available()) return nil;
    if (!wq_mcm_safe_identifier(identifier)) return nil;
    wq_mcm_ensure_state();

    NSString *key = [NSString stringWithFormat:@"%llu:%@:%d:%llu:%@:%llx",
        containerClass, identifier, group ? 1 : 0, part, partDomain ?: @"", flags];

    [gMCMLock lock];
    WQMCMLease *existing = gMCMLeases[key];
    if (existing.activated && existing.rootPath.length) {
        NSString *cached = existing.rootPath;
        [gMCMLock unlock];
        return cached;
    }

    WQMCMAPI *api = wq_mcm_api();
    void *query = api->queryCreate();
    if (!query) {
        [gMCMLock unlock];
        return nil;
    }

    api->querySetClass(query, containerClass);
    xpc_object_t val = xpc_string_create(identifier.UTF8String);
    if (group) api->querySetGroupIdentifiers(query, val);
    else api->querySetIdentifiers(query, val);
#if !OS_OBJECT_USE_OBJC
    xpc_release(val);
#endif
    api->querySetFlags(query, flags);
    if (part != 0 && !api->querySetPart) {
        api->queryFree(query);
        [gMCMLock unlock];
        return nil;
    }
    if (api->querySetPart) api->querySetPart(query, part);
    if (partDomain.length && api->querySetPartDomain) {
        api->querySetPartDomain(query, partDomain.fileSystemRepresentation);
    }

    void *obj = api->queryGetSingle(query);
    if (!obj) {
        api->queryFree(query);
        [gMCMLock unlock];
        return nil;
    }

    const char *rawPath = api->objectGetPath(obj);
    NSString *root = rawPath ? wq_mcm_norm(@(rawPath)) : nil;
    if (!root.length || ![root hasPrefix:@"/"]) {
        api->queryFree(query);
        [gMCMLock unlock];
        return nil;
    }

    void *copied = api->objectCopy(obj);
    char *token = copied ? api->objectCopyToken(copied) : NULL;
    BOOL tokenPresent = token && token[0] != '\0';
    free(token);
    BOOL activated = tokenPresent && api->objectActivate(copied, false);
    if (!activated) {
        if (copied) api->objectFree(copied);
        api->queryFree(query);
        [gMCMLock unlock];
        return nil;
    }

    int fd = open(root.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0 && errno == EPERM) {
        if (copied) api->objectFree(copied);
        api->queryFree(query);
        [gMCMLock unlock];
        return nil;
    }
    if (fd >= 0) close(fd);

    WQMCMLease *lease = [WQMCMLease new];
    lease->_query = query;
    lease->_activation = copied;
    lease.rootPath = root;
    lease.activated = YES;
    gMCMLeases[key] = lease;
    [gMCMLock unlock];
    return root;
}

static NSDictionary<NSString *, NSString *> *wq_mcm_iterate_paths_to_ids(uint64_t containerClass, BOOL refresh)
{
    wq_mcm_ensure_state();
    [gMCMLock lock];
    NSDictionary<NSString *, NSString *> *cached = refresh ? nil : gMCMPathToID[@(containerClass)];
    [gMCMLock unlock];
    if (cached) return cached;

    WQMCMAPI *api = wq_mcm_api();
    if (!wq_mcm_api_available() || !api->queryIterate || !api->objectGetIdentifier) return @{};

    void *query = api->queryCreate();
    if (!query) return @{};
    api->querySetClass(query, containerClass);
    api->querySetFlags(query, kWQMCMMetadataFlags);
    if (api->querySetPart) api->querySetPart(query, 0);

    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary new];
    api->queryIterate(query, ^bool(void *object) {
        if (!object) return true;
        const char *rawID = api->objectGetIdentifier(object);
        const char *rawPath = api->objectGetPath(object);
        if (rawID && rawPath) {
            NSString *ident = @(rawID);
            NSString *path = wq_mcm_norm(@(rawPath));
            if (wq_mcm_safe_identifier(ident) && path.length) map[path] = ident;
        }
        return map.count < 4096;
    });
    api->queryFree(query);

    [gMCMLock lock];
    gMCMPathToID[@(containerClass)] = [map copy];
    [gMCMLock unlock];
    return map;
}

static BOOL wq_mcm_parse_container_path(NSString *path, uint64_t *outClass, BOOL *outGroup,
                                        NSString **outContainerName, NSString **outRootPath)
{
    NSString *p = wq_mcm_norm(path);
    typedef struct {
        __unsafe_unretained NSString *prefix;
        uint64_t containerClass;
        BOOL group;
    } RootSpec;
    static const RootSpec specs[] = {
        { @"/private/var/mobile/Containers/Data/Application/", 2, NO },
        { @"/private/var/mobile/Containers/Shared/AppGroup/", 7, YES },
        { @"/private/var/mobile/Containers/Data/PluginKitPlugin/", 4, NO },
        { @"/private/var/mobile/Containers/Data/VPNPlugin/", 6, NO },
        { @"/private/var/mobile/Containers/Data/InternalDaemon/", 10, NO },
        { @"/private/var/containers/Data/System/", 12, NO },
        { @"/private/var/containers/Shared/SystemGroup/", 13, YES },
    };
    for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
        NSString *prefix = specs[i].prefix;
        if (![p hasPrefix:prefix]) continue;
        NSString *rest = [p substringFromIndex:prefix.length];
        if (!rest.length) return NO;
        NSRange slash = [rest rangeOfString:@"/"];
        NSString *child = slash.location == NSNotFound ? rest : [rest substringToIndex:slash.location];
        if (!child.length || [child isEqualToString:@"."] || [child isEqualToString:@".."]) return NO;
        *outClass = specs[i].containerClass;
        *outGroup = specs[i].group;
        *outContainerName = child;
        *outRootPath = [prefix stringByAppendingString:child];
        return YES;
    }
    return NO;
}

static NSString *wq_mcm_identifier_for_container(uint64_t containerClass, NSString *containerName, NSString *containerRoot)
{
    if (containerClass == 13) return containerName;
    if (containerClass == 2 || containerClass == 4) {
        NSString *lsID = wq_bundle_id_for_container(containerRoot);
        if (wq_mcm_safe_identifier(lsID)) return lsID;
    }
    NSString *meta = [containerRoot stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:meta];
    NSString *metaID = [dict[@"MCMMetadataIdentifier"] isKindOfClass:NSString.class] ? dict[@"MCMMetadataIdentifier"] : nil;
    if (wq_mcm_safe_identifier(metaID)) return metaID;

    NSDictionary<NSString *, NSString *> *map = wq_mcm_iterate_paths_to_ids(containerClass, NO);
    NSString *found = map[containerRoot];
    if (!found) {
        map = wq_mcm_iterate_paths_to_ids(containerClass, YES);
        found = map[containerRoot];
    }
    return found;
}

BOOL wq_mcm_grant_path(NSString *path)
{
    if (!wq_mcm_is_mobile_house_arrest() || !path.length) return NO;
    uint64_t containerClass = 0;
    BOOL group = NO;
    NSString *containerName = nil;
    NSString *containerRoot = nil;
    if (!wq_mcm_parse_container_path(path, &containerClass, &group, &containerName, &containerRoot)) {
        return NO;
    }

    NSString *identifier = wq_mcm_identifier_for_container(containerClass, containerName, containerRoot);
    if (!identifier.length) return NO;

    NSString *activatedRoot = nil;
    if (containerClass == 13) {
        if ([identifier isEqualToString:@"systemgroup.com.apple.mobilegestaltcache"]) {
            activatedRoot = wq_mcm_activate(13, identifier, YES, 3, nil, kWQMCMReadWritePartFlags)
                ?: wq_mcm_activate(12, @"com.apple.geod", NO, 3,
                    @"../../../../../../containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches",
                    kWQMCMReadWritePartFlags)
                ?: wq_mcm_activate(13, identifier, YES, 0, nil, kWQMCMFlags);
        } else if ([identifier isEqualToString:@"systemgroup.com.apple.installcoordinationd"]) {
            activatedRoot = wq_mcm_activate(13, identifier, YES, 3, @"../InstallCoordination", kWQMCMReadWritePartFlags)
                ?: wq_mcm_activate(13, identifier, YES, 0, nil, kWQMCMFlags);
        } else {
            activatedRoot = wq_mcm_activate(13, identifier, YES, 0, nil, kWQMCMFlags)
                ?: wq_mcm_activate(13, identifier, YES, 3, nil, kWQMCMReadWritePartFlags);
        }
    } else {
        activatedRoot = wq_mcm_activate(containerClass, identifier, group, 0, nil, kWQMCMFlags);
    }

    if (!activatedRoot.length) return NO;
    NSString *target = wq_mcm_norm(path);
    int fd = open(target.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd >= 0) { close(fd); return YES; }
    return errno != EPERM;
}

NSString *wq_mcm_app_data_container(NSString *bundleID)
{
    if (!wq_mcm_is_mobile_house_arrest() || !wq_mcm_safe_identifier(bundleID)) return nil;
    return wq_mcm_activate(2, bundleID, NO, 0, nil, kWQMCMFlags);
}

static NSArray<NSString *> *wq_mcm_ls_candidate_identifiers(void)
{
    NSString *lsRoot = wq_mcm_activate(10, @"com.apple.lsd", NO, 0, nil, kWQMCMFlags);
    if (!lsRoot.length) return @[];
    NSString *caches = [lsRoot stringByAppendingPathComponent:@"Library/Caches"];
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:caches error:nil];
    NSMutableOrderedSet<NSString *> *result = [NSMutableOrderedSet orderedSet];

    for (NSString *name in names ?: @[]) {
        if (![name hasPrefix:@"com.apple.LaunchServices-"] || ![name hasSuffix:@".csstore"]) continue;
        NSString *storePath = [caches stringByAppendingPathComponent:name];
        NSData *data = [NSData dataWithContentsOfFile:storePath options:NSDataReadingMappedIfSafe error:nil];
        if (!data.length || data.length > 64 * 1024 * 1024) continue;
        const uint8_t *bytes = data.bytes;
        NSUInteger start = NSNotFound;
        for (NSUInteger i = 0; i <= data.length; i++) {
            BOOL ok = i < data.length && (
                (bytes[i] >= 'a' && bytes[i] <= 'z') || (bytes[i] >= 'A' && bytes[i] <= 'Z') ||
                (bytes[i] >= '0' && bytes[i] <= '9') || bytes[i] == '.' || bytes[i] == '-' || bytes[i] == '_');
            if (ok) {
                if (start == NSNotFound) start = i;
                continue;
            }
            if (start == NSNotFound) continue;
            NSUInteger len = i - start;
            if (len >= 3 && len <= 255) {
                NSString *ident = [[NSString alloc] initWithBytes:bytes + start length:len encoding:NSUTF8StringEncoding];
                if (wq_mcm_safe_identifier(ident) && [ident containsString:@"."] &&
                    ![ident hasPrefix:@"."] && ![ident hasSuffix:@"."] && ![ident containsString:@".."]) {
                    [result addObject:ident];
                    if (result.count >= 16384) break;
                }
            }
            start = NSNotFound;
        }
        if (result.count >= 16384) break;
    }

    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defSel = NSSelectorFromString(@"defaultWorkspace");
    if (wsClass && [wsClass respondsToSelector:defSel]) {
        id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defSel);
        SEL allSel = NSSelectorFromString(@"allApplications");
        if (ws && [ws respondsToSelector:allSel]) {
            NSArray *apps = ((id (*)(id, SEL))objc_msgSend)(ws, allSel);
            SEL appIDSel = NSSelectorFromString(@"applicationIdentifier");
            for (id proxy in apps ?: @[]) {
                if (![proxy respondsToSelector:appIDSel]) continue;
                NSString *ident = ((id (*)(id, SEL))objc_msgSend)(proxy, appIDSel);
                if (wq_mcm_safe_identifier(ident)) [result addObject:ident];
            }
        }
    }
    return result.array;
}

NSString *wq_mcm_find_ls_store(void)
{
    if (!wq_mcm_is_mobile_house_arrest()) return nil;
    NSString *lsRoot = wq_mcm_activate(10, @"com.apple.lsd", NO, 0, nil, kWQMCMFlags);
    if (!lsRoot.length) return nil;
    NSString *caches = [lsRoot stringByAppendingPathComponent:@"Library/Caches"];
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:caches error:nil];
    NSString *best = nil;
    NSDate *bestDate = nil;
    for (NSString *name in items ?: @[]) {
        if (![name hasPrefix:@"com.apple.LaunchServices-"] || ![name hasSuffix:@".csstore"]) continue;
        NSString *p = [caches stringByAppendingPathComponent:name];
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
        NSDate *mod = attrs[NSFileModificationDate];
        if (!best || (mod && (!bestDate || [mod compare:bestDate] == NSOrderedDescending))) {
            best = p;
            bestDate = mod;
        }
    }
    return best;
}

NSArray<NSString *> *wq_mcm_enumerate_containers(NSString *basePath)
{
    if (!wq_mcm_is_mobile_house_arrest() || !basePath.length) return nil;
    NSString *base = wq_mcm_norm(basePath);
    uint64_t containerClass = 0;
    BOOL group = NO;
    if ([base isEqualToString:@"/private/var/mobile/Containers/Data/Application"]) containerClass = 2;
    else if ([base isEqualToString:@"/private/var/mobile/Containers/Shared/AppGroup"]) { containerClass = 7; group = YES; }
    else if ([base isEqualToString:@"/private/var/mobile/Containers/Data/PluginKitPlugin"]) containerClass = 4;
    else if ([base isEqualToString:@"/private/var/mobile/Containers/Data/VPNPlugin"]) containerClass = 6;
    else if ([base isEqualToString:@"/private/var/mobile/Containers/Data/InternalDaemon"]) containerClass = 10;
    else if ([base isEqualToString:@"/private/var/containers/Data/System"]) containerClass = 12;
    else return nil;

    NSDictionary<NSString *, NSString *> *iterated = wq_mcm_iterate_paths_to_ids(containerClass, YES);
    NSMutableOrderedSet<NSString *> *identifiers = [NSMutableOrderedSet orderedSetWithArray:iterated.allValues];

    if (containerClass == 2) {
        [identifiers addObjectsFromArray:wq_mcm_ls_candidate_identifiers()];
        [identifiers addObjectsFromArray:@[
            @"com.apple.PosterBoard", @"com.apple.mobilesafari", @"com.apple.Preferences",
            @"com.apple.springboard", @"com.apple.Health", @"com.apple.Passbook"
        ]];
    }

    NSMutableOrderedSet<NSString *> *paths = [NSMutableOrderedSet orderedSet];
    for (NSString *ident in identifiers) {
        NSString *root = wq_mcm_activate(containerClass, ident, group, 0, nil, kWQMCMFlags);
        if (root.length && [wq_mcm_norm(root).stringByDeletingLastPathComponent isEqualToString:base]) {
            [paths addObject:root];
        }
    }
    if (paths.count == 0) return nil;
    return [paths.array sortedArrayUsingSelector:@selector(compare:)];
}
