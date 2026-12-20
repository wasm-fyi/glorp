#include <stdlib.h>
#include "glorp_shim.h"
#include "xxhash.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "sat_blur.hpp"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static uint8_t clamp_u8(int32_t v) {
    return static_cast<uint8_t>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

static void synth_image(uint8_t* img, int32_t w, int32_t h) {
    for (int32_t y = 0; y < h; ++y) {
        for (int32_t x = 0; x < w; ++x) {
            float n = stb_perlin_noise3(x * 0.06f, y * 0.06f, 0.5f, 0, 0, 0);
            int32_t grid = (((x / 16) + (y / 16)) & 1) ? 220 : 40;
            int32_t base = static_cast<int32_t>((n * 0.5f + 0.5f) * 200.0f);
            size_t off = static_cast<size_t>((y * w + x) * 4);
            img[off + 0] = clamp_u8((base + grid) >> 1);
            img[off + 1] = clamp_u8(base + ((x * 55) / w));
            img[off + 2] = clamp_u8(255 - base + ((y * 40) / h));
            img[off + 3] = 255;
        }
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const int32_t w = 128;
    const int32_t h = 128;
    const size_t img_bytes = static_cast<size_t>(w * h * 4);
    const size_t sat_elems = static_cast<size_t>((w + 1) * (h + 1) * 4);

    uint8_t* buf_a = static_cast<uint8_t*>(malloc(img_bytes));
    uint8_t* buf_b = static_cast<uint8_t*>(malloc(img_bytes));
    uint8_t* buf_var = static_cast<uint8_t*>(malloc(img_bytes));
    uint64_t* sat_tbl = static_cast<uint64_t*>(malloc(sat_elems * sizeof(uint64_t)));

    synth_image(buf_a, w, h);

    // 3-pass box blur approximating Gaussian smoothing
    sat::box_blur_pass(buf_a, buf_b, sat_tbl, w, h, 3);
    sat::box_blur_pass(buf_b, buf_a, sat_tbl, w, h, 2);
    sat::box_blur_pass(buf_a, buf_b, sat_tbl, w, h, 2);

    // Spatially-varying anisotropic blur from the same SAT
    sat::variable_radius_blur(buf_b, buf_var, sat_tbl, w, h);

    uint64_t digest = 0xCAFEBABE12345678ULL;
    digest = XXH64(buf_b, img_bytes, digest);
    digest = XXH64(buf_var, img_bytes, digest);

    free(sat_tbl);
    free(buf_var);
    free(buf_b);
    free(buf_a);
    return digest;
}
