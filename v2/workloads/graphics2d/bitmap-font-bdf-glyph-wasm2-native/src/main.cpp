#include "bdf_data.hpp"
#include "bdf_font.hpp"
#include "blitter.hpp"
#include "glorp_shim.h"

#include <stdint.h>
#include <string.h>

// Sorted by ((uint32_t)left << 16) | right for binary search
static constexpr KernPair kKernTable[] = {
    {'A', 'T', -1}, {'A', 'V', -2}, {'A', 'W', -2}, {'A', 'Y', -2},
    {'F', 'a', -1}, {'F', 'o', -1}, {'L', 'T', -1}, {'L', 'V', -2},
    {'L', 'W', -2}, {'L', 'Y', -2}, {'P', 'a', -1}, {'P', 'o', -1},
    {'T', 'a', -1}, {'T', 'e', -1}, {'T', 'o', -1}, {'T', 'r', -1},
    {'V', 'a', -2}, {'V', 'e', -1}, {'V', 'o', -2}, {'W', 'a', -1},
    {'W', 'e', -1}, {'W', 'o', -1}, {'Y', 'a', -2}, {'Y', 'e', -2},
    {'Y', 'o', -2}, {'f', 'f', -1}, {'r', 'a', -1}, {'v', 'o', -1},
};

static bool verify_kats(const BdfFont &font) {
    if (font.num_glyphs != 73) return false;

    const BdfGlyphMetrics *gA = font.find_glyph('A');
    const BdfGlyphMetrics *gi = font.find_glyph('i');
    const BdfGlyphMetrics *gg = font.find_glyph('g');
    const BdfGlyphMetrics *gW = font.find_glyph('W');
    if (!gA || !gi || !gg || !gW) return false;

    if (gA->width != 6 || gA->height != 8 || gA->dwidth_x != 7) return false;
    if (gi->width != 1 || gi->xoff != 1 || gi->dwidth_x != 3) return false;
    if (gg->yoff != -2 || gg->height != 8) return false;
    if (gW->width != 9 || gW->dwidth_x != 9) return false;

    // Kerning verification: "AV" width == A.dwidth + V.dwidth - 2 == 7 + 7 - 2 == 12
    if (measure_text_width(font, "AV") != 12) return false;
    if (measure_text_width(font, "AW") != 14) return false;

    // Scissor clipping test on a 16x16 mini canvas
    uint32_t mini_buf[16 * 16];
    Canvas mini{16, 16, mini_buf};
    mini.clear(0xFF000000u);
    ClipRect clip{2, 2, 12, 14};
    LayoutResult lr = blit_text_wrapped(mini, font, "WAIT", -1, 10, 11, clip, 0xFFFFFFFFu);
    if (lr.lit_pixels == 0 || lr.clipped_pixels == 0) return false;

    // Ensure pixels outside clip remained untouched
    for (int32_t y = 0; y < 16; ++y) {
        for (int32_t x = 0; x < 16; ++x) {
            if (x < clip.x0 || x >= clip.x1 || y < clip.y0 || y >= clip.y1) {
                if (mini.pixels[y * 16 + x] != 0xFF000000u) return false;
            }
        }
    }
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    BdfFont font;
    font.kerns = kKernTable;
    font.num_kerns = sizeof(kKernTable) / sizeof(kKernTable[0]);

    if (!font.parse_bdf(kSampleBdfFont, sizeof(kSampleBdfFont) - 1)) {
        return 0xDEAD0001ULL;
    }
    if (!verify_kats(font)) {
        return 0xDEAD0002ULL;
    }

    constexpr int32_t W = 256;
    constexpr int32_t H = 160;
    uint32_t *fb = static_cast<uint32_t *>(glorp_malloc(static_cast<size_t>(W * H) * sizeof(uint32_t)));
    if (!fb) return 0xDEAD0003ULL;

    Canvas canvas{W, H, fb};
    canvas.clear(0xFF141820u);

    static const char *const kParagraphs[] = {
        "WAVING AWAY: Typography with Kerning & Clipping!",
        "The quick brown fox jumps over 42 lazy dogs (gyjpq).",
        "AT Vast Wave: Yo-Yo Toffee; LT/PA kerning pairs!",
        "X11 BDF v2.1 bit-packed glyph atlas: 0123456789.",
        "Varying widths: iiiii vs WWWWW, mmmmm vs lllll.",
        "Descenders hang below baseline: g j p q y ; , ( )",
    };
    static const uint32_t kColors[] = {
        0xFFF5E6C8u, 0xFF88D4FFu, 0xFFA8F0A0u, 0xFFFFB080u, 0xFFE0B0FFu, 0xFFFFFFFFu,
    };

    uint64_t acc = glorp_fnv1a64_init();
    for (size_t i = 0; i < font.num_glyphs; ++i) {
        acc = glorp_fnv1a64_u64(acc, font.glyphs[i].codepoint);
        acc = glorp_fnv1a64_u64(acc, font.glyphs[i].bit_offset);
    }

    for (int pass = 0; pass < 4; ++pass) {
        canvas.clear(0xFF141820u ^ static_cast<uint32_t>(pass * 0x010101));
        for (int p = 0; p < 6; ++p) {
            ClipRect clip{
                6 + (pass * 5),
                4 + p * 25,
                W - 8 - (pass * 3),
                27 + p * 25,
            };
            LayoutResult lr = blit_text_wrapped(
                canvas,
                font,
                kParagraphs[(p + pass) % 6],
                4 + pass * 3,
                16 + p * 25,
                11,
                clip,
                kColors[(p + pass) % 6]);
            acc = glorp_fnv1a64_u64(acc, lr.lit_pixels);
            acc = glorp_fnv1a64_u64(acc, lr.clipped_pixels);
            acc = glorp_fnv1a64_u64(acc, static_cast<uint64_t>(lr.end_x));
            acc = glorp_fnv1a64_u64(acc, lr.lines);
        }
        acc = glorp_fnv1a64_bytes(acc, canvas.pixels, static_cast<size_t>(W * H) * sizeof(uint32_t));
    }

    return acc;
}
