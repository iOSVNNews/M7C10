//
//  M7CStubs.m
//  M7C10 engine tests: M7CAccess replaced by fixtures, so the 3105 code can
//  run on the Mac. com.example.game has a container; com.example.denied has
//  one that worse_query refuses.
//
//  GPL-3.0-or-later.
//

#import "M7C/Host/M7CAccess.h"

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
BOOL m7c_open_application(NSString *bundleID) { (void)bundleID; return NO; }
void m7c_log(NSString *message) { (void)message; }
NSString *m7c_language_code(void) { return @"en"; }
NSString *m7c_localized(NSString *key) { return key; }
void m7c_set_open_folder_handler(void (^handler)(NSString *)) { (void)handler; }
void m7c_set_open_log_handler(void (^handler)(void)) { (void)handler; }
void m7c_open_folder(NSString *path) { (void)path; }
void m7c_open_log(void) {}
