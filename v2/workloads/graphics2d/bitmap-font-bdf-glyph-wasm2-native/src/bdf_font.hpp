#pragma once

#include <stdint.h>
#include <stddef.h>

struct BdfGlyphMetrics {
    uint16_t codepoint;
    uint8_t width;
    uint8_t height;
    int8_t xoff;
    int8_t yoff;
    int8_t dwidth_x;
    uint32_t bit_offset; // Offset in bits inside bit-packed glyph atlas
};

struct KernPair {
    uint16_t left;
    uint16_t right;
    int8_t dx;
};

struct BdfFont {
    int32_t bbox_w = 0;
    int32_t bbox_h = 0;
    int32_t bbox_xoff = 0;
    int32_t bbox_yoff = 0;
    int32_t ascent = 9;
    int32_t descent = 3;

    BdfGlyphMetrics *glyphs = nullptr;
    size_t num_glyphs = 0;
    size_t glyph_cap = 0;

    uint8_t *atlas_bits = nullptr;
    size_t atlas_bit_len = 0;
    size_t atlas_byte_cap = 0;

    const KernPair *kerns = nullptr;
    size_t num_kerns = 0;

    bool parse_bdf(const char *src, size_t len);
    const BdfGlyphMetrics *find_glyph(uint16_t codepoint) const;
    int32_t lookup_kern(uint16_t left, uint16_t right) const;

    inline bool sample_atlas_bit(const BdfGlyphMetrics *g, int32_t gx, int32_t gy) const {
        const uint32_t bit_idx = g->bit_offset + static_cast<uint32_t>(gy) * g->width + static_cast<uint32_t>(gx);
        return ((atlas_bits[bit_idx >> 3] >> (7u - (bit_idx & 7u))) & 1u) != 0;
    }
};
