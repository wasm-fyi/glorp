#include "leb128.h"

void cursor_init(ByteCursor *c, const uint8_t *data, size_t len) {
    c->data = data;
    c->pos = 0;
    c->end = len;
    c->padded_count = 0;
}

LebStatus leb_read_u8(ByteCursor *c, uint8_t *out) {
    if (c->pos >= c->end) return LEB_ERR_EOF;
    *out = c->data[c->pos++];
    return LEB_OK;
}

LebStatus leb_read_u32_le(ByteCursor *c, uint32_t *out) {
    if (c->end - c->pos < 4) return LEB_ERR_EOF;
    uint32_t v = (uint32_t)c->data[c->pos] |
                 ((uint32_t)c->data[c->pos + 1] << 8) |
                 ((uint32_t)c->data[c->pos + 2] << 16) |
                 ((uint32_t)c->data[c->pos + 3] << 24);
    c->pos += 4;
    *out = v;
    return LEB_OK;
}

LebStatus leb_skip_bytes(ByteCursor *c, size_t n) {
    if (c->end - c->pos < n) return LEB_ERR_EOF;
    c->pos += n;
    return LEB_OK;
}

LebStatus leb_read_u32(ByteCursor *c, uint32_t *out) {
    uint32_t result = 0;
    uint32_t shift = 0;
    uint8_t last = 0;
    for (uint32_t i = 0; i < 5; i++) {
        if (c->pos >= c->end) return LEB_ERR_EOF;
        uint8_t b = c->data[c->pos++];
        if (i == 4 && (b & 0xf0u) != 0) {
            return (b & 0x80u) ? LEB_ERR_TOO_LONG : LEB_ERR_OVERFLOW_BITS;
        }
        result |= (uint32_t)(b & 0x7fu) << shift;
        if ((b & 0x80u) == 0) {
            if (i > 0 && b == 0) c->padded_count++;
            *out = result;
            return LEB_OK;
        }
        last = b;
        shift += 7;
    }
    (void)last;
    return LEB_ERR_TOO_LONG;
}

LebStatus leb_read_u64(ByteCursor *c, uint64_t *out) {
    uint64_t result = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 10; i++) {
        if (c->pos >= c->end) return LEB_ERR_EOF;
        uint8_t b = c->data[c->pos++];
        if (i == 9 && (b & 0xfeu) != 0) {
            return (b & 0x80u) ? LEB_ERR_TOO_LONG : LEB_ERR_OVERFLOW_BITS;
        }
        result |= (uint64_t)(b & 0x7fu) << shift;
        if ((b & 0x80u) == 0) {
            if (i > 0 && b == 0) c->padded_count++;
            *out = result;
            return LEB_OK;
        }
        shift += 7;
    }
    return LEB_ERR_TOO_LONG;
}

LebStatus leb_read_s32(ByteCursor *c, int32_t *out) {
    uint32_t result = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 5; i++) {
        if (c->pos >= c->end) return LEB_ERR_EOF;
        uint8_t b = c->data[c->pos++];
        if (i == 4) {
            if ((b & 0x80u) != 0) return LEB_ERR_TOO_LONG;
            /* Unused upper 3 bits (bits 4..6) must all match bit 3 (sign bit of int32) */
            uint8_t sign_bit = (b & 0x08u);
            uint8_t hi_bits = (b & 0x70u);
            if ((sign_bit == 0 && hi_bits != 0) || (sign_bit != 0 && hi_bits != 0x70u)) {
                return LEB_ERR_OVERFLOW_BITS;
            }
        }
        result |= (uint32_t)(b & 0x7fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 32 && (b & 0x40u) != 0) {
                result |= (~0u << shift);
            }
            if (i > 0 && (b == 0x00u || b == 0x7fu)) c->padded_count++;
            *out = (int32_t)result;
            return LEB_OK;
        }
    }
    return LEB_ERR_TOO_LONG;
}

LebStatus leb_read_s33(ByteCursor *c, int64_t *out) {
    uint64_t result = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 5; i++) {
        if (c->pos >= c->end) return LEB_ERR_EOF;
        uint8_t b = c->data[c->pos++];
        if (i == 4) {
            if ((b & 0x80u) != 0) return LEB_ERR_TOO_LONG;
            /* 33-bit signed: bit 4 is sign bit; bits 5..6 must match bit 4 */
            uint8_t sign_bit = (b & 0x10u);
            uint8_t hi_bits = (b & 0x60u);
            if ((sign_bit == 0 && hi_bits != 0) || (sign_bit != 0 && hi_bits != 0x60u)) {
                return LEB_ERR_OVERFLOW_BITS;
            }
        }
        result |= (uint64_t)(b & 0x7fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 64 && (b & 0x40u) != 0) {
                result |= (~0ULL << shift);
            }
            *out = (int64_t)result;
            return LEB_OK;
        }
    }
    return LEB_ERR_TOO_LONG;
}

LebStatus leb_read_s64(ByteCursor *c, int64_t *out) {
    uint64_t result = 0;
    uint32_t shift = 0;
    for (uint32_t i = 0; i < 10; i++) {
        if (c->pos >= c->end) return LEB_ERR_EOF;
        uint8_t b = c->data[c->pos++];
        if (i == 9) {
            if ((b & 0x80u) != 0) return LEB_ERR_TOO_LONG;
            /* Unused upper 6 bits (bits 1..6) must match bit 0 */
            if (b != 0x00u && b != 0x7fu) return LEB_ERR_OVERFLOW_BITS;
        }
        result |= (uint64_t)(b & 0x7fu) << shift;
        shift += 7;
        if ((b & 0x80u) == 0) {
            if (shift < 64 && (b & 0x40u) != 0) {
                result |= (~0ULL << shift);
            }
            if (i > 0 && (b == 0x00u || b == 0x7fu)) c->padded_count++;
            *out = (int64_t)result;
            return LEB_OK;
        }
    }
    return LEB_ERR_TOO_LONG;
}

size_t leb_write_u32(uint8_t *dst, uint32_t v) {
    size_t n = 0;
    do {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v != 0) b |= 0x80u;
        dst[n++] = b;
    } while (v != 0);
    return n;
}

size_t leb_write_u32_padded(uint8_t *dst, uint32_t v, size_t width) {
    size_t n = 0;
    for (size_t i = 0; i < width; i++) {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (i + 1 < width) b |= 0x80u;
        dst[n++] = b;
    }
    return n;
}

size_t leb_write_s32(uint8_t *dst, int32_t v) {
    return leb_write_s64(dst, (int64_t)v);
}

size_t leb_write_s64(uint8_t *dst, int64_t v) {
    size_t n = 0;
    for (;;) {
        uint8_t b = (uint8_t)(v & 0x7f);
        v >>= 7;
        int sign_bit = (b & 0x40u) != 0;
        int done = (v == 0 && !sign_bit) || (v == -1 && sign_bit);
        dst[n++] = done ? b : (uint8_t)(b | 0x80u);
        if (done) break;
    }
    return n;
}
