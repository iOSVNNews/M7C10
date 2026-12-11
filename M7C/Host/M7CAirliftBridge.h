//
//  M7CAirliftBridge.h
//  M7C10
//
//  Foundation-only Objective-C wrapper around AirliftFFI so M7C3105 Swift
//  engine code can use AirLift on iOS while macOS unit tests compile cleanly
//  against M7CStubs.m without linking ios-arm64 static libraries.
//
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL m7c_airlift_set_target_host(NSString *host);
BOOL m7c_airlift_set_target_hosts(NSArray<NSString *> *hosts);
void m7c_airlift_clear_target_hosts(void);

NSData *_Nullable m7c_airlift_read_file(
    NSString *pairingPath,
    NSString *iosPath,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
);

BOOL m7c_airlift_write_dir(
    NSString *pairingPath,
    NSString *sourceDir,
    NSString *targetDir,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
);

BOOL m7c_airlift_inject_folder(
    NSString *pairingPath,
    NSString *folderPath,
    NSString *targetParentDir,
    NSString *destName,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
);

BOOL m7c_airlift_respring(
    NSString *pairingPath,
    void (^_Nullable logHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
);

BOOL m7c_airlift_start_syslog_stream(
    NSString *pairingPath,
    void (^lineHandler)(NSString *line),
    NSError *_Nullable *_Nullable error
);

void m7c_airlift_stop_syslog_stream(void);

#ifdef __cplusplus
extern "C" {
#endif
__attribute__((visibility("default"), used))
int ALGetGrappaToken(
    uint32_t in_version,
    uint32_t in_device_type,
    uint32_t in_protocol_version,
    uint8_t *out_buf,
    size_t max_len,
    size_t *out_len,
    char *err_buf,
    size_t err_len
);
#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
