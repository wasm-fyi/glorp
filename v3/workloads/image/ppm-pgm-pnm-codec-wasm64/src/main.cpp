#include "pnm.hpp"
#include "glorp_shim.h"

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    uint64_t hash = glorp_fnv1a64_init();

    // 1. Construct a 16-bit HDR RGB slab (48x48), serialize to P3 ASCII with comments, parse back
    {
        const uint32_t w = 48, h = 48, maxval = 65535;
        uint16_t *slab = static_cast<uint16_t *>(glorp_malloc(w * h * 3 * sizeof(uint16_t)));
        for (uint32_t y = 0; y < h; y++) {
            for (uint32_t x = 0; x < w; x++) {
                size_t idx = (y * w + x) * 3;
                slab[idx + 0] = static_cast<uint16_t>((x * 1365u + y * 97u) & 0xFFFFu);
                slab[idx + 1] = static_cast<uint16_t>((y * 1365u + (x ^ y) * 257u) & 0xFFFFu);
                slab[idx + 2] = static_cast<uint16_t>(((x + y) * 682u) & 0xFFFFu);
            }
        }
        ByteBuffer p3_buf;
        if (!pnm_write_p3_ascii(w, h, maxval, slab, p3_buf)) return 1;

        PnmImage parsed;
        if (!pnm_parse(p3_buf.data, p3_buf.len, parsed)) return 2;

        uint8_t *tonemapped = static_cast<uint8_t *>(glorp_malloc(w * h * 3));
        if (!pnm_tonemap_16_to_8(parsed, 2.2f, tonemapped)) return 3;

        // Serialize tonemapped 8-bit RGB to binary P6 and re-parse
        uint16_t *rgb8_as_16 = static_cast<uint16_t *>(glorp_malloc(w * h * 3 * sizeof(uint16_t)));
        for (size_t i = 0; i < w * h * 3; i++) rgb8_as_16[i] = tonemapped[i];

        ByteBuffer p6_buf;
        if (!pnm_write_binary(PnmFormat::P6_RgbBin, w, h, 255, rgb8_as_16, p6_buf)) return 4;

        PnmImage parsed_p6;
        if (!pnm_parse(p6_buf.data, p6_buf.len, parsed_p6)) return 5;

        hash = glorp_fnv1a64_u64(hash, p3_buf.len);
        hash = glorp_fnv1a64_u64(hash, p6_buf.len);
        hash = glorp_fnv1a64_bytes(hash, tonemapped, w * h * 3);
        hash = glorp_fnv1a64_bytes(hash, parsed_p6.rgb16, w * h * 3 * sizeof(uint16_t));
    }

    // 2. Construct a 16-bit binary P5 grayscale PGM (64x64), parse, tonemap, and re-serialize
    {
        const uint32_t w = 64, h = 64, maxval = 4095;
        uint16_t *slab = static_cast<uint16_t *>(glorp_malloc(w * h * 3 * sizeof(uint16_t)));
        for (uint32_t y = 0; y < h; y++) {
            for (uint32_t x = 0; x < w; x++) {
                uint16_t v = static_cast<uint16_t>(((x * x + y * y) * 19u) % (maxval + 1));
                size_t idx = (y * w + x) * 3;
                slab[idx + 0] = v;
                slab[idx + 1] = v;
                slab[idx + 2] = v;
            }
        }
        ByteBuffer p5_buf;
        if (!pnm_write_binary(PnmFormat::P5_GrayBin, w, h, maxval, slab, p5_buf)) return 6;

        PnmImage parsed_p5;
        if (!pnm_parse(p5_buf.data, p5_buf.len, parsed_p5)) return 7;

        uint8_t *tonemapped = static_cast<uint8_t *>(glorp_malloc(w * h * 3));
        if (!pnm_tonemap_16_to_8(parsed_p5, 1.75f, tonemapped)) return 8;

        hash = glorp_fnv1a64_u64(hash, p5_buf.len);
        hash = glorp_fnv1a64_bytes(hash, tonemapped, w * h * 3);
    }

    return hash;
}
