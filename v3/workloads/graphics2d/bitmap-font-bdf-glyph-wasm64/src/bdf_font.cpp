#include "bdf_font.hpp"
#include "glorp_shim.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static bool starts_with(const char *line, size_t line_len, const char *kw) {
    size_t kw_len = strlen(kw);
    if (line_len < kw_len) return false;
    if (memcmp(line, kw, kw_len) != 0) return false;
    return line_len == kw_len || line[kw_len] == ' ' || line[kw_len] == '\t';
}

static const char *skip_ws(const char *p, const char *end) {
    while (p < end && (*p == ' ' || *p == '\t')) ++p;
    return p;
}

static int32_t parse_int(const char **pp, const char *end) {
    const char *p = skip_ws(*pp, end);
    bool neg = false;
    if (p < end && *p == '-') {
        neg = true;
        ++p;
    }
    int32_t v = 0;
    while (p < end && *p >= '0' && *p <= '9') {
        v = v * 10 + (*p - '0');
        ++p;
    }
    *pp = p;
    return neg ? -v : v;
}

static void push_atlas_bit(BdfFont &font, bool bit) {
    size_t byte_idx = font.atlas_bit_len >> 3;
    if (byte_idx >= font.atlas_byte_cap) {
        size_t new_cap = font.atlas_byte_cap == 0 ? 512 : font.atlas_byte_cap * 2;
        uint8_t *nb = static_cast<uint8_t *>(glorp_realloc(font.atlas_bits, new_cap));
        if (!nb) return;
        memset(nb + font.atlas_byte_cap, 0, new_cap - font.atlas_byte_cap);
        font.atlas_bits = nb;
        font.atlas_byte_cap = new_cap;
    }
    if (bit) {
        uint8_t shift = static_cast<uint8_t>(7u - (font.atlas_bit_len & 7u));
        font.atlas_bits[byte_idx] |= static_cast<uint8_t>(1u << shift);
    }
    ++font.atlas_bit_len;
}

static int cmp_glyph(const void *a, const void *b) {
    const auto *ga = static_cast<const BdfGlyphMetrics *>(a);
    const auto *gb = static_cast<const BdfGlyphMetrics *>(b);
    return static_cast<int>(ga->codepoint) - static_cast<int>(gb->codepoint);
}

bool BdfFont::parse_bdf(const char *src, size_t len) {
    glyph_cap = 128;
    num_glyphs = 0;
    glyphs = static_cast<BdfGlyphMetrics *>(glorp_malloc(glyph_cap * sizeof(BdfGlyphMetrics)));
    atlas_byte_cap = 1024;
    atlas_bits = static_cast<uint8_t *>(glorp_calloc(atlas_byte_cap, 1));
    atlas_bit_len = 0;
    if (!glyphs || !atlas_bits) return false;

    bool in_char = false;
    bool in_bitmap = false;
    BdfGlyphMetrics cur{};
    int32_t bitmap_row = 0;

    const char *p = src;
    const char *end = src + len;

    while (p < end) {
        const char *nl = static_cast<const char *>(memchr(p, '\n', static_cast<size_t>(end - p)));
        const char *line_end = nl ? nl : end;
        if (line_end > p && line_end[-1] == '\r') --line_end;
        size_t line_len = static_cast<size_t>(line_end - p);

        if (in_bitmap) {
            if (starts_with(p, line_len, "ENDCHAR")) {
                if (num_glyphs >= glyph_cap) {
                    size_t new_cap = glyph_cap * 2;
                    auto *ng = static_cast<BdfGlyphMetrics *>(
                        glorp_realloc(glyphs, new_cap * sizeof(BdfGlyphMetrics)));
                    if (!ng) return false;
                    glyphs = ng;
                    glyph_cap = new_cap;
                }
                glyphs[num_glyphs++] = cur;
                in_char = false;
                in_bitmap = false;
            } else if (bitmap_row < cur.height) {
                // Unpack hex row MSB-first and bit-pack only the exact cur.width bits into atlas
                int32_t col = 0;
                for (const char *hp = p; hp < line_end && col < cur.width; ++hp) {
                    int nib = hex_val(*hp);
                    if (nib < 0) continue;
                    for (int b = 3; b >= 0 && col < cur.width; --b, ++col) {
                        push_atlas_bit(*this, ((nib >> b) & 1) != 0);
                    }
                }
                while (col < cur.width) {
                    push_atlas_bit(*this, false);
                    ++col;
                }
                ++bitmap_row;
            }
        } else if (starts_with(p, line_len, "FONTBOUNDINGBOX")) {
            const char *q = p + 15;
            bbox_w = parse_int(&q, line_end);
            bbox_h = parse_int(&q, line_end);
            bbox_xoff = parse_int(&q, line_end);
            bbox_yoff = parse_int(&q, line_end);
        } else if (starts_with(p, line_len, "FONT_ASCENT")) {
            const char *q = p + 11;
            ascent = parse_int(&q, line_end);
        } else if (starts_with(p, line_len, "FONT_DESCENT")) {
            const char *q = p + 12;
            descent = parse_int(&q, line_end);
        } else if (starts_with(p, line_len, "STARTCHAR")) {
            in_char = true;
            cur = BdfGlyphMetrics{};
        } else if (in_char && starts_with(p, line_len, "ENCODING")) {
            const char *q = p + 8;
            cur.codepoint = static_cast<uint16_t>(parse_int(&q, line_end));
        } else if (in_char && starts_with(p, line_len, "DWIDTH")) {
            const char *q = p + 6;
            cur.dwidth_x = static_cast<int8_t>(parse_int(&q, line_end));
        } else if (in_char && starts_with(p, line_len, "BBX")) {
            const char *q = p + 3;
            cur.width = static_cast<uint8_t>(parse_int(&q, line_end));
            cur.height = static_cast<uint8_t>(parse_int(&q, line_end));
            cur.xoff = static_cast<int8_t>(parse_int(&q, line_end));
            cur.yoff = static_cast<int8_t>(parse_int(&q, line_end));
        } else if (in_char && starts_with(p, line_len, "BITMAP")) {
            cur.bit_offset = static_cast<uint32_t>(atlas_bit_len);
            bitmap_row = 0;
            in_bitmap = true;
        }

        p = nl ? (nl + 1) : end;
    }

    qsort(glyphs, num_glyphs, sizeof(BdfGlyphMetrics), cmp_glyph);
    return num_glyphs > 0;
}

const BdfGlyphMetrics *BdfFont::find_glyph(uint16_t codepoint) const {
    size_t lo = 0;
    size_t hi = num_glyphs;
    while (lo < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        uint16_t cp = glyphs[mid].codepoint;
        if (cp == codepoint) return &glyphs[mid];
        if (cp < codepoint) lo = mid + 1;
        else hi = mid;
    }
    return nullptr;
}

int32_t BdfFont::lookup_kern(uint16_t left, uint16_t right) const {
    if (!kerns || num_kerns == 0) return 0;
    uint32_t key = (static_cast<uint32_t>(left) << 16) | static_cast<uint32_t>(right);
    size_t lo = 0;
    size_t hi = num_kerns;
    while (lo < hi) {
        size_t mid = lo + ((hi - lo) >> 1);
        uint32_t mkey = (static_cast<uint32_t>(kerns[mid].left) << 16) |
                        static_cast<uint32_t>(kerns[mid].right);
        if (mkey == key) return kerns[mid].dx;
        if (mkey < key) lo = mid + 1;
        else hi = mid;
    }
    return 0;
}
