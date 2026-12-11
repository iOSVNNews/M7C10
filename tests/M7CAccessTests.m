//
//  M7CAccessTests.m
//  M7C10: the access gate between the 3105 code and other apps' data.
//  The WQ Files functions it calls are replaced by fixtures here.
//
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>
#import "M7C/Host/M7CAccess.h"

static NSMutableArray<NSString *> *granted;
static NSArray<NSString *> *lsPaths;
static NSDictionary<NSString *, NSString *> *lsIDs;
static NSDictionary<NSString *, NSString *> *labels;
static NSString *language = @"en";
static int failures;

// Fixtures for WQ Files (WQAccess.h, WQLaunchServices.h, WQLocalization.h).
BOOL wq_grant(NSString *path);
BOOL wq_grant(NSString *path) { [granted addObject:path]; return YES; }
NSArray<NSString *> *wq_ls_container_paths(NSString *storeHint);
NSArray<NSString *> *wq_ls_container_paths(NSString *storeHint) { (void)storeHint; return lsPaths; }
NSString *wq_bundle_id_for_container(NSString *path);
NSString *wq_bundle_id_for_container(NSString *path) { return lsIDs[path]; }
NSString *wq_container_label(NSString *dir);
NSString *wq_container_label(NSString *dir) { return labels[dir]; }
BOOL wq_display_names_loaded(void);
BOOL wq_display_names_loaded(void) { return YES; }
void wq_load_display_names(void);
void wq_load_display_names(void) {}
void wq_log(NSString *format, ...);
void wq_log(NSString *format, ...) { (void)format; }
NSString *WQLanguageInUse(void);
NSString *WQLanguageInUse(void) { return language; }

#define CHECK(cond, what) do { \
    if (cond) printf("ok   %s\n", what); \
    else { failures++; printf("FAIL %s (line %d)\n", what, __LINE__); } \
} while (0)

int main(void)
{
    @autoreleasepool {
        granted = [NSMutableArray array];
        NSString *uuidA = @"6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E";
        NSString *uuidB = @"0A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9";
        NSString *appA = [@"/private/var/mobile/Containers/Data/Application/" stringByAppendingString:uuidA];
        NSString *appB = [@"/private/var/mobile/Containers/Data/Application/" stringByAppendingString:uuidB];
        NSString *group = @"/private/var/mobile/Containers/Shared/AppGroup/11111111-2222-4333-8444-555555555555";

        // What counts as an app data container.
        CHECK(m7c_is_app_data_container(appA), "a data container with /private");
        CHECK(m7c_is_app_data_container([@"/var/mobile/Containers/Data/Application/" stringByAppendingString:uuidA]),
              "a data container without /private");
        CHECK(!m7c_is_app_data_container([appA stringByAppendingPathComponent:@"Documents"]), "a folder inside it is not one");
        CHECK(!m7c_is_app_data_container(@"/private/var/mobile/Containers/Data/Application/not-a-uuid"), "a name that is no UUID");
        CHECK(!m7c_is_app_data_container(group), "an App Group is not an app data container");
        CHECK(!m7c_is_app_data_container(@"/private/var/mobile/Containers/Data/Application/../../../../etc"), "a path that climbs out");
        CHECK(!m7c_is_app_data_container(@""), "an empty path");

        // The grant refuses what worse_query must never be asked for.
        CHECK(!m7c_grant(@""), "no grant for an empty path");
        CHECK(!m7c_grant(@"relative/path"), "no grant for a relative path");
        CHECK(granted.count == 0, "refused paths never reach worse_query");
        CHECK(m7c_grant(appA) && [granted.lastObject isEqualToString:appA], "an absolute path is passed to worse_query");

        // Finding an app's container: database first, then the container's own label.
        lsPaths = @[group, appA, appB];
        lsIDs = @{ appA: @"com.example.game", group: @"com.example.shared" };
        labels = @{ appB: @"com.other.app" };
        CHECK([m7c_app_data_container(@"com.example.game") isEqualToString:appA], "found through the app database");
        CHECK([m7c_app_data_container(@"com.other.app") isEqualToString:appB], "found through the container label");
        CHECK(m7c_app_data_container(@"com.example.shared") == nil, "an App Group's identifier finds no app container");
        CHECK(m7c_app_data_container(@"com.not.installed") == nil, "an app that isn't installed");
        CHECK(m7c_app_data_container(@"") == nil, "an empty bundle id");
        lsPaths = nil;
        CHECK(m7c_app_data_container(@"com.example.game") == nil, "no database, no answer");

        // The language the 3105 screens use.
        language = @"vi";
        CHECK([m7c_language_code() isEqualToString:@"vi"], "Vietnamese");
        language = @"zh-Hant";
        CHECK([m7c_language_code() isEqualToString:@"zh-Hans"], "Chinese maps to the Simplified table");
        language = @"de";
        CHECK([m7c_language_code() isEqualToString:@"en"], "other languages fall back to English");
        CHECK([m7c_localized(@"m7c.no.such.key") isEqualToString:@"m7c.no.such.key"], "a missing string shows its key");

        printf("%s: %d failure(s)\n", failures ? "FAILED" : "PASSED", failures);
    }
    return failures ? 1 : 0;
}
