#ifndef WOFF2_TYPES_H
#define WOFF2_TYPES_H

#include "glorp_shim.h"
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>

#define WOFF2_SIGNATURE 0x774F4632u /* 'wOF2' */
#define SFNT_TRUETYPE   0x00010000u
#define SFNT_CHECKSUM_MAGIC 0xB1B0AFBAu

#define TAG_HEAD 0x68656164u
#define TAG_HHEA 0x68686561u
#define TAG_HMTX 0x686d7478u
#define TAG_MAXP 0x6d617870u
#define TAG_NAME 0x6e616d65u
#define TAG_OS2  0x4f532f32u
#define TAG_POST 0x706f7374u
#define TAG_CMAP 0x636d6170u
#define TAG_GLYF 0x676c7966u
#define TAG_LOCA 0x6c6f6361u

#define WOFF2_FLAG_TRANSFORM_GLYF_LOCA 0x00u

typedef struct {
    uint32_t tag;
    uint32_t orig_length;
    uint32_t transform_length;
    bool has_transform;
    uint32_t transform_version;
    uint32_t sfnt_offset;
    uint32_t sfnt_checksum;
    const uint8_t *src_data;
} Woff2Table;

typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t pos;
} ByteWriter;

typedef struct {
    const uint8_t *buf;
    size_t len;
    size_t pos;
} ByteReader;

static inline uint16_t be16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline int16_t be16s(const uint8_t *p) {
    return (int16_t)be16(p);
}

static inline uint32_t be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static inline void wbe16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static inline void wbe32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static inline void bw_init(ByteWriter *w, uint8_t *buf, size_t cap) {
    w->buf = buf;
    w->cap = cap;
    w->pos = 0;
}

static inline void bw_u8(ByteWriter *w, uint8_t v) {
    if (w->pos < w->cap) w->buf[w->pos] = v;
    w->pos++;
}

static inline void bw_u16(ByteWriter *w, uint16_t v) {
    if (w->pos + 2 <= w->cap) wbe16(w->buf + w->pos, v);
    w->pos += 2;
}

static inline void bw_i16(ByteWriter *w, int16_t v) {
    bw_u16(w, (uint16_t)v);
}

static inline void bw_u32(ByteWriter *w, uint32_t v) {
    if (w->pos + 4 <= w->cap) wbe32(w->buf + w->pos, v);
    w->pos += 4;
}

static inline void bw_bytes(ByteWriter *w, const uint8_t *src, size_t n) {
    if (w->pos + n <= w->cap && n > 0) {
        memcpy(w->buf + w->pos, src, n);
    }
    w->pos += n;
}

static inline void bw_align4(ByteWriter *w) {
    while ((w->pos & 3u) != 0) bw_u8(w, 0);
}

static inline bool br_u8(ByteReader *r, uint8_t *out) {
    if (r->pos >= r->len) return false;
    *out = r->buf[r->pos++];
    return true;
}

static inline bool br_u16(ByteReader *r, uint16_t *out) {
    if (r->pos + 2 > r->len) return false;
    *out = be16(r->buf + r->pos);
    r->pos += 2;
    return true;
}

static inline bool br_i16(ByteReader *r, int16_t *out) {
    uint16_t u;
    if (!br_u16(r, &u)) return false;
    *out = (int16_t)u;
    return true;
}

static inline bool br_u32(ByteReader *r, uint32_t *out) {
    if (r->pos + 4 > r->len) return false;
    *out = be32(r->buf + r->pos);
    r->pos += 4;
    return true;
}

bool read_uint_base128(ByteReader *r, uint32_t *out);
void write_uint_base128(ByteWriter *w, uint32_t val);
bool read_255_uint16(ByteReader *r, uint16_t *out);
void write_255_uint16(ByteWriter *w, uint16_t val);

bool woff2_reconstruct_glyf_loca(
    const uint8_t *tglyf, size_t tglyf_len,
    uint8_t **out_glyf, size_t *out_glyf_len,
    uint8_t **out_loca, size_t *out_loca_len,
    uint16_t *out_num_glyphs, uint16_t *out_index_format
);

size_t woff2_build_sample_transformed_glyf(
    uint16_t num_glyphs, uint16_t index_format, uint32_t seed,
    uint8_t *out_buf, size_t out_cap
);

int woff2_build_font_container(
    uint16_t num_glyphs, uint16_t index_format, uint32_t seed,
    uint8_t *out_woff2, size_t out_cap, size_t *out_len
);

int woff2_to_sfnt(
    const uint8_t *woff2, size_t woff2_len,
    uint8_t **out_sfnt, size_t *out_sfnt_len
);

uint32_t sfnt_compute_checksum_simd(const uint8_t *data, size_t len);

#endif
