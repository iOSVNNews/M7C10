//
//  M7CStubs.m
//  M7C10 engine tests: M7CAccess & AirLift stubs replaced by fixtures, so the
//  Swift engine code can run on the Mac.
//
//  GPL-3.0-or-later.
//

#import "M7C/Host/M7CAccess.h"
#import "M7C/Host/M7CAirliftBridge.h"

static NSString *const M7CTestGame = @"/private/var/mobile/Containers/Data/Application/6F1C2D3E-4A5B-4C6D-8E7F-901A2B3C4D5E";
static NSString *const M7CTestDenied = @"/private/var/mobile/Containers/Data/Application/0A1B2C3D-4E5F-4061-8273-94A5B6C7D8E9";

BOOL m7c_grant(NSString *path) { return path.length > 0 && ![path isEqualToString:M7CTestDenied]; }
NSString *m7c_app_data_container(NSString *bundleID)
{
    if ([bundleID isEqualToString:@"com.example.game"]) return M7CTestGame;
    if ([bundleID isEqualToString:@"com.example.denied"]) return M7CTestDenied;
    return nil;
}
BOOL m7c_is_app_data_container(NSString *path) { return [path isEqualToString:M7CTestGame] || [path isEqualToString:M7CTestDenied]; }
NSString *m7c_access_backend_name(void) { return @"worse_query"; }
NSArray<NSString *> *m7c_discover_pairing_files(void) { return @[]; }
NSString *m7c_device_machine(void) { return @"arm64-test"; }
NSDictionary<NSString *, id> *m7c_copy_mobilegestalt_image(void) { return nil; }
void m7c_set_app_container_fallback(NSString *_Nullable (^resolver)(NSString *)) { (void)resolver; }
void m7c_set_access_backend_provider(NSString *(^provider)(void)) { (void)provider; }
BOOL m7c_open_application(NSString *bundleID) { (void)bundleID; return NO; }
void m7c_log(NSString *message) { (void)message; }
NSString *m7c_language_code(void) { return @"en"; }
NSString *m7c_localized(NSString *key) { return key; }
void m7c_set_open_folder_handler(void (^handler)(NSString *)) { (void)handler; }
void m7c_set_open_log_handler(void (^handler)(void)) { (void)handler; }
void m7c_open_folder(NSString *path) { (void)path; }
void m7c_open_log(void) {}

BOOL m7c_airlift_set_target_host(NSString *host) { return host.length > 0; }
BOOL m7c_airlift_set_target_hosts(NSArray<NSString *> *hosts) { (void)hosts; return YES; }
void m7c_airlift_clear_target_hosts(void) {}

NSData *_Nullable m7c_airlift_read_file(
    NSString *pairingPath,
    NSString *iosPath,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
) {
    (void)pairingPath;
    (void)iosPath;
    (void)logHandler;
    if (error) {
        *error = [NSError errorWithDomain:@"M7CAirliftStub"
                                     code:-1
                                 userInfo:@{ NSLocalizedDescriptionKey: @"AirLift stub active on macOS" }];
    }
    return nil;
}

BOOL m7c_airlift_write_dir(
    NSString *pairingPath,
    NSString *sourceDir,
    NSString *targetDir,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
) {
    (void)pairingPath;
    (void)sourceDir;
    (void)targetDir;
    (void)logHandler;
    if (error) {
        *error = [NSError errorWithDomain:@"M7CAirliftStub"
                                     code:-1
                                 userInfo:@{ NSLocalizedDescriptionKey: @"AirLift stub active on macOS" }];
    }
    return NO;
}

BOOL m7c_airlift_inject_folder(
    NSString *pairingPath,
    NSString *folderPath,
    NSString *targetParentDir,
    NSString *destName,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
) {
    (void)pairingPath;
    (void)folderPath;
    (void)targetParentDir;
    (void)destName;
    (void)logHandler;
    if (error) {
        *error = [NSError errorWithDomain:@"M7CAirliftStub"
                                     code:-1
                                 userInfo:@{ NSLocalizedDescriptionKey: @"AirLift stub active on macOS" }];
    }
    return NO;
}

BOOL m7c_airlift_respring(
    NSString *pairingPath,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
) {
    (void)pairingPath;
    (void)logHandler;
    if (error) {
        *error = [NSError errorWithDomain:@"M7CAirliftStub"
                                     code:-1
                                 userInfo:@{ NSLocalizedDescriptionKey: @"AirLift stub active on macOS" }];
    }
    return NO;
}

BOOL m7c_airlift_start_syslog_stream(
    NSString *pairingPath,
    void (^lineHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
) {
    (void)pairingPath;
    (void)lineHandler;
    if (error) {
        *error = [NSError errorWithDomain:@"M7CAirliftStub"
                                     code:-1
                                 userInfo:@{ NSLocalizedDescriptionKey: @"AirLift stub active on macOS" }];
    }
    return NO;
}

void m7c_airlift_stop_syslog_stream(void) {}
