// M7C10's iOS on-device remote pairing bridge.
// GPL-3.0-or-later.

#ifndef M7C_PAIRING_H
#define M7C_PAIRING_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct M7CPairingSession M7CPairingSession;

typedef void (*M7CPairingReadyCallback)(void *context,
                                        const char *service_id,
                                        uint16_t port,
                                        const char *const *txt_keys,
                                        const char *const *txt_values,
                                        size_t txt_count);
typedef void (*M7CPairingPinCallback)(void *context, const char *pin);

typedef struct {
    char *error;
    char *device_name;
    char *device_model;
    char *device_udid;
} M7CPairingResult;

M7CPairingSession *m7c_pairing_session_new(void);
int32_t m7c_pairing_session_run(M7CPairingSession *session,
                                const char *output_path,
                                M7CPairingReadyCallback ready_callback,
                                M7CPairingPinCallback pin_callback,
                                void *context,
                                M7CPairingResult *result);
void m7c_pairing_session_cancel(M7CPairingSession *session);
void m7c_pairing_session_free(M7CPairingSession *session);
void m7c_pairing_result_free(M7CPairingResult *result);

#ifdef __cplusplus
}
#endif

#endif
