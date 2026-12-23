#ifndef VP_GUEST_CORE_H
#define VP_GUEST_CORE_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

enum VPGuestStatus {
    VP_GUEST_OK = 0, VP_GUEST_BAD_PE = 1, VP_GUEST_ARCH = 2,
    VP_GUEST_BUDGET = 3, VP_GUEST_UNSUPPORTED = 4, VP_GUEST_FAULT = 5,
    VP_GUEST_STEP_LIMIT = 6
};
typedef struct VPGuestResult {
    uint32_t status;
    uint32_t exit_code;
    uint64_t instructions;
    uint32_t fault_rva;
    uint32_t image_bytes;
} VPGuestResult;

VPGuestResult vp_guest_run(const uint8_t *file, size_t size, uint32_t max_image, uint64_t steps);
VPGuestResult vp_guest_self_test(void);
const char *vp_guest_status_name(uint32_t status);
#ifdef __cplusplus
}
#endif
#endif
