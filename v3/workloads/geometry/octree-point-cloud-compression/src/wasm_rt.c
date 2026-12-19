#include <stddef.h>
#include <stdint.h>

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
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
    uint8_t *d = (uint8_t *)dst;
    uint8_t b = (uint8_t)c;
    for (size_t i = 0; i < n; i++) d[i] = b;
    return dst;
}

typedef unsigned __int128 u128;

__int128 __multi3(__int128 a, __int128 b) {
    uint64_t a_lo = (uint64_t)a;
    uint64_t a_hi = (uint64_t)((u128)a >> 64);
    uint64_t b_lo = (uint64_t)b;
    uint64_t b_hi = (uint64_t)((u128)b >> 64);

    uint64_t a0 = a_lo & 0xFFFFFFFFULL;
    uint64_t a1 = a_lo >> 32;
    uint64_t b0 = b_lo & 0xFFFFFFFFULL;
    uint64_t b1 = b_lo >> 32;

    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a_lo * b_hi + a_hi * b_lo;
    return (__int128)(((u128)hi << 64) | (u128)lo);
}

// Wasm 3.0 multi-memory slab FFI (merged by wasm-merge against src/stream_slab.wat)
__attribute__((import_module("stream_slab"), import_name("slab_reset")))
void imp_slab_reset(void);

__attribute__((import_module("stream_slab"), import_name("slab_upload")))
void imp_slab_upload(uint64_t dst_slab_off, const void *src_m0, uint64_t len);

__attribute__((import_module("stream_slab"), import_name("slab_download")))
void imp_slab_download(void *dst_m0, uint64_t src_slab_off, uint64_t len);

__attribute__((import_module("stream_slab"), import_name("slab_digest")))
uint64_t imp_slab_digest(uint64_t byte_len);

void slab_reset(void) { imp_slab_reset(); }
void slab_upload(uint64_t dst_slab_off, const void *src_m0, uint64_t len) { imp_slab_upload(dst_slab_off, src_m0, len); }
void slab_download(void *dst_m0, uint64_t src_slab_off, uint64_t len) { imp_slab_download(dst_m0, src_slab_off, len); }
uint64_t slab_digest(uint64_t byte_len) { return imp_slab_digest(byte_len); }
