#ifndef SQLITE_VARINT_HPP
#define SQLITE_VARINT_HPP

#include <stdint.h>
#include <stddef.h>

/* Big-endian integer helpers matching SQLite3 on-disk format */
static inline uint16_t get_be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static inline uint32_t get_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           (uint32_t)p[3];
}

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

/* SQLite3 1..9-byte big-endian varint encoder */
static inline uint32_t put_varint64(uint8_t *p, uint64_t v) {
    if (v <= 0x7FULL) {
        p[0] = (uint8_t)v;
        return 1u;
    }
    if (v <= 0x3FFFULL) {
        p[0] = (uint8_t)((v >> 7) | 0x80u);
        p[1] = (uint8_t)(v & 0x7Fu);
        return 2u;
    }
    if (v & (((uint64_t)0xFF000000ULL) << 32)) {
        p[8] = (uint8_t)v;
        v >>= 8;
        for (int i = 7; i >= 0; i--) {
            p[i] = (uint8_t)((v & 0x7Fu) | 0x80u);
            v >>= 7;
        }
        return 9u;
    }
    uint8_t buf[9];
    uint32_t n = 0u;
    do {
        buf[n++] = (uint8_t)((v & 0x7Fu) | 0x80u);
        v >>= 7;
    } while (v != 0ULL);
    buf[0] &= 0x7Fu;
    for (uint32_t i = 0u; i < n; i++) {
        p[i] = buf[n - 1u - i];
    }
    return n;
}

/* SQLite3 1..9-byte big-endian varint decoder */
static inline uint32_t get_varint64(const uint8_t *p, uint64_t *out) {
    uint64_t v = 0ULL;
    for (uint32_t i = 0u; i < 8u; i++) {
        uint8_t b = p[i];
        v = (v << 7) | (uint64_t)(b & 0x7Fu);
        if ((b & 0x80u) == 0u) {
            *out = v;
            return i + 1u;
        }
    }
    v = (v << 8) | (uint64_t)p[8];
    *out = v;
    return 9u;
}

#endif /* SQLITE_VARINT_HPP */
