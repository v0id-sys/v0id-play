#ifndef VP_DIAGNOSTICS_H
#define VP_DIAGNOSTICS_H
#include <stdint.h>
#include <stdbool.h>
uint64_t vp_available_bytes(void);
uint64_t vp_footprint_bytes(void);
bool vp_debugger_attached(void);
#endif
