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
    VP_GUEST_STEP_LIMIT = 6, VP_GUEST_YIELDED = 7
};
typedef struct VPGuestResult {
    uint32_t status, exit_code;
    uint64_t instructions;
    uint32_t fault_rva, image_bytes;
} VPGuestResult;
typedef struct VPGuestSession VPGuestSession;
enum { VP_SCREEN_WIDTH = 320, VP_SCREEN_HEIGHT = 180 };
typedef struct VPGuestPad {
    uint16_t buttons;
    uint8_t lt, rt;
    int16_t lx, ly, rx, ry;
} VPGuestPad;
VPGuestResult vp_guest_run(const uint8_t *file, size_t size, uint32_t max_image, uint64_t steps);
VPGuestResult vp_guest_self_test(void);
const char *vp_guest_status_name(uint32_t status);
/* All guest addresses remain offsets in a separate virtual address space. */
VPGuestSession *vp_session_create(const uint8_t *file, size_t size, uint32_t budget, VPGuestResult *result);
VPGuestSession *vp_session_demo(uint32_t budget, VPGuestResult *result);
void vp_session_destroy(VPGuestSession *s);
void vp_session_input(VPGuestSession *s, VPGuestPad pad, uint32_t milliseconds);
VPGuestResult vp_session_step(VPGuestSession *s, uint64_t instructions);
size_t vp_session_frame(const VPGuestSession *s, uint32_t *rgba, size_t capacity);
#ifdef __cplusplus
}
#endif
#endif
