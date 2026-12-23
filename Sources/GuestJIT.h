#ifndef VP_GUEST_JIT_H
#define VP_GUEST_JIT_H
#include <stddef.h>
#include <stdint.h>
// Converts a strictly validated, register-only block to ARM64 words.
// Returns word count, or 0 if the block or output capacity is unsupported.
size_t vp_jit_translate(const uint8_t *x86,size_t len,uint32_t *arm,size_t capacity);
typedef struct { uint32_t status; uint32_t value; uint32_t instruction_words; } VPJITResult;
VPJITResult vp_jit_probe(void); // explicit developer test; never automatic
#endif
