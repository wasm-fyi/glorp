#include <stddef.h>
#include <stdint.h>

void *memcpy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    __builtin_memset(dst, c, n);
    return dst;
}

/* Mutually tail-recursive segment driver using Wasm 3.0 return_call over 64-bit pointers */
extern void argon2_run_segment(uint32_t type, uint32_t pass, uint32_t lane, uint32_t slice);

static uint64_t argon2_seg_odd(uint32_t type, uint32_t pass, uint32_t lane, uint32_t slice,
                               uint32_t total_passes, uint32_t lanes, uint64_t acc);

__attribute__((noinline))
static uint64_t argon2_seg_even(uint32_t type, uint32_t pass, uint32_t lane, uint32_t slice,
                                uint32_t total_passes, uint32_t lanes, uint64_t acc) {
    if (pass >= total_passes) return acc;
    argon2_run_segment(type, pass, lane, slice);
    uint64_t next_acc = (acc * 1099511628211ULL) ^ (((uint64_t)pass << 16) | ((uint64_t)slice << 8) | lane);
    uint32_t next_lane = lane + 1;
    uint32_t next_slice = slice;
    uint32_t next_pass = pass;
    if (next_lane >= lanes) {
        next_lane = 0;
        next_slice++;
        if (next_slice >= 4) {
            next_slice = 0;
            next_pass++;
        }
    }
    __attribute__((musttail))
    return argon2_seg_odd(type, next_pass, next_lane, next_slice, total_passes, lanes, next_acc);
}

__attribute__((noinline))
static uint64_t argon2_seg_odd(uint32_t type, uint32_t pass, uint32_t lane, uint32_t slice,
                               uint32_t total_passes, uint32_t lanes, uint64_t acc) {
    if (pass >= total_passes) return acc;
    argon2_run_segment(type, pass, lane, slice);
    uint64_t next_acc = (acc * 1099511628211ULL) ^ (((uint64_t)pass << 16) | ((uint64_t)slice << 8) | lane);
    uint32_t next_lane = lane + 1;
    uint32_t next_slice = slice;
    uint32_t next_pass = pass;
    if (next_lane >= lanes) {
        next_lane = 0;
        next_slice++;
        if (next_slice >= 4) {
            next_slice = 0;
            next_pass++;
        }
    }
    __attribute__((musttail))
    return argon2_seg_even(type, next_pass, next_lane, next_slice, total_passes, lanes, next_acc);
}

uint64_t argon2_drive_segments_tail(uint32_t type, uint32_t total_passes, uint32_t lanes) {
    return argon2_seg_even(type, 0, 0, 0, total_passes, lanes, 14695981039346656037ULL);
}
