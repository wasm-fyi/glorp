#include "glorp_shim.h"
#include "xxhash.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "resampler.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static uint8_t clamp_u8(int32_t v) {
    return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

static void synth_rgba_image(uint8_t* dst, int32_t w, int32_t h) {
    for (int32_t y = 0; y < h; ++y) {
        for (int32_t x = 0; x < w; ++x) {
            float fx = static_cast<float>(x) * 0.08f;
            float fy = static_cast<float>(y) * 0.08f;
            float n1 = stb_perlin_noise3(fx, fy, 0.35f, 0, 0, 0);
            float n2 = stb_perlin_noise3(fx * 2.1f, fy * 2.1f, 1.7f, 0, 0, 0);

            int32_t checker = (((x >> 3) ^ (y >> 3)) & 1) ? 45 : -25;
            int32_t r = static_cast<int32_t>((n1 * 0.5f + 0.5f) * 200.0f) + checker;
            int32_t g = static_cast<int32_t>((n2 * 0.5f + 0.5f) * 180.0f) + (x * 60 / w);
            int32_t b = static_cast<int32_t>(((n1 - n2) * 0.5f + 0.5f) * 210.0f) + (y * 50 / h);

            // Sharp transparent cutout + soft alpha border to exercise premultiplied-alpha clamping
            int32_t dx = x - (w / 2);
            int32_t dy = y - (h / 2);
            int32_t d2 = dx * dx + dy * dy;
            int32_t alpha = 255;
            if (d2 < 14 * 14) {
                alpha = 0;
            } else if (d2 < 19 * 19) {
                alpha = (d2 - 14 * 14) * 255 / (19 * 19 - 14 * 14);
            } else if (x < 4 || x >= w - 4 || y < 4 || y >= h - 4) {
                alpha = 0;
            }

            size_t off = static_cast<size_t>((y * w + x) * 4);
            dst[off + 0] = clamp_u8(r);
            dst[off + 1] = clamp_u8(g);
            dst[off + 2] = clamp_u8(b);
            dst[off + 3] = clamp_u8(alpha);
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t src_w = 96;
    const int32_t src_h = 96;
    const int32_t up_w = 160;
    const int32_t up_h = 160;
    const int32_t dn_w = 72;
    const int32_t dn_h = 72;
    const int32_t bil_w = 128;
    const int32_t bil_h = 96;

    uint8_t* src = static_cast<uint8_t*>(malloc(static_cast<size_t>(src_w * src_h * 4)));
    uint8_t* up  = static_cast<uint8_t*>(malloc(static_cast<size_t>(up_w * up_h * 4)));
    uint8_t* dn  = static_cast<uint8_t*>(malloc(static_cast<size_t>(dn_w * dn_h * 4)));
    uint8_t* bil = static_cast<uint8_t*>(malloc(static_cast<size_t>(bil_w * bil_h * 4)));

    synth_rgba_image(src, src_w, src_h);

    // 1. Catmull-Rom upscale (96x96 -> 160x160)
    img::resample_separable(src, src_w, src_h, up, up_w, up_h, img::Kernel::CatmullRom);
    // 2. Mitchell-Netravali downsample (160x160 -> 72x72)
    img::resample_separable(up, up_w, up_h, dn, dn_w, dn_h, img::Kernel::MitchellNetravali);
    // 3. Bilinear aspect-ratio resize (96x96 -> 128x96)
    img::resample_separable(src, src_w, src_h, bil, bil_w, bil_h, img::Kernel::Bilinear);

    uint64_t h = 0x123456789ABCDEF0ULL;
    h = XXH64(up, static_cast<size_t>(up_w * up_h * 4), h);
    h = XXH64(dn, static_cast<size_t>(dn_w * dn_h * 4), h);
    h = XXH64(bil, static_cast<size_t>(bil_w * bil_h * 4), h);

    free(bil);
    free(dn);
    free(up);
    free(src);
    return h;
}
