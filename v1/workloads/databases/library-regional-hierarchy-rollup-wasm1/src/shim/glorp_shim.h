/*
 * glorp freestanding Wasm C/C++ runtime shim (zero host imports, pure & idempotent).
 *
 * Provides deterministic heap allocation (resettable per benchmark invocation via
 * glorp_heap_reset() so repeated calls in the same Wasm instance never leak memory),
 * standard memory/string/ctype/stdlib/math helpers, and minimal freestanding headers
 * so real open-source C/C++ libraries compile cleanly to pure core Wasm (v1/v2/v3)
 * with imports: "none".
 *
 * Licensed under MIT (Copyright 2026 wasm-fyi contributors / JairusSW).
 */
#ifndef GLORP_SHIM_H
#define GLORP_SHIM_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Call at the beginning of every benchmark() invocation to guarantee idempotency. */
void glorp_heap_reset(void);
void *glorp_malloc(size_t size);
void *glorp_calloc(size_t nmemb, size_t size);
void *glorp_realloc(void *ptr, size_t size);
void glorp_free(void *ptr);

/* Deterministic FNV-1a / SplitMix64 helpers for hashing outputs and generating corpora */
static inline uint64_t glorp_fnv1a64_init(void) { return 14695981039346656037ULL; }
static inline uint64_t glorp_fnv1a64_bytes(uint64_t h, const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0; i < len; i++) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}
static inline uint64_t glorp_fnv1a64_u64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    return h;
}
static inline uint64_t glorp_splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

#ifdef __cplusplus
}
#endif
#endif /* GLORP_SHIM_H */
