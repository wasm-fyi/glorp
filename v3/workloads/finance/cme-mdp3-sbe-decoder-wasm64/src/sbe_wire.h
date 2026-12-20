#ifndef SBE_WIRE_H
#define SBE_WIRE_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>

/* Unaligned little-endian wire readers (safe on Wasm32) */
static inline uint16_t sbe_u16(const uint8_t *p) {
    uint16_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint32_t sbe_u32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline int32_t sbe_i32(const uint8_t *p) {
    int32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint64_t sbe_u64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline int64_t sbe_i64(const uint8_t *p) {
    int64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline int8_t sbe_i8(const uint8_t *p) {
    return (int8_t)p[0];
}

static inline void sbe_put_u16(uint8_t *p, uint16_t v) { memcpy(p, &v, sizeof(v)); }
static inline void sbe_put_u32(uint8_t *p, uint32_t v) { memcpy(p, &v, sizeof(v)); }
static inline void sbe_put_i32(uint8_t *p, int32_t v)  { memcpy(p, &v, sizeof(v)); }
static inline void sbe_put_u64(uint8_t *p, uint64_t v) { memcpy(p, &v, sizeof(v)); }
static inline void sbe_put_i64(uint8_t *p, int64_t v)  { memcpy(p, &v, sizeof(v)); }

typedef struct {
    const uint8_t *cursor;
    uint32_t remaining;
} SbeSlice;

static inline SbeSlice sbe_advance(SbeSlice s, uint32_t n) {
    SbeSlice out;
    if (n > s.remaining) {
        out.cursor = NULL;
        out.remaining = 0;
    } else {
        out.cursor = s.cursor + n;
        out.remaining = s.remaining - n;
    }
    return out;
}

#endif
