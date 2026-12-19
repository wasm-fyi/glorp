#include "lut3d.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static inline uint32_t quant10(float v) {
    float c = v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
    int32_t q = static_cast<int32_t>(c * 1023.0f + 0.5f);
    return static_cast<uint32_t>(q);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Lut3D lut;
    lut.table = static_cast<Color4 *>(glorp_malloc(static_cast<size_t>(LUT_ENTRIES) * sizeof(Color4)));
    Color4 *src = static_cast<Color4 *>(glorp_malloc(static_cast<size_t>(FRAME_PIXELS) * sizeof(Color4)));
    Color4 *dst = static_cast<Color4 *>(glorp_malloc(static_cast<size_t>(FRAME_PIXELS) * sizeof(Color4)));

    build_film_emulation_lut(lut);
    generate_test_frame(src);
    grade_frame_tetrahedral(lut, src, dst, FRAME_PIXELS);

    // Pack 10-bit graded pixels and measure tetrahedral vs trilinear delta on swatch row
    uint32_t *packed = static_cast<uint32_t *>(glorp_malloc(static_cast<size_t>(FRAME_PIXELS) * sizeof(uint32_t)));
    uint64_t sum_r = 0, sum_g = 0, sum_b = 0;
    for (int i = 0; i < FRAME_PIXELS; ++i) {
        uint32_t qr = quant10(dst[i].r);
        uint32_t qg = quant10(dst[i].g);
        uint32_t qb = quant10(dst[i].b);
        packed[i] = (qr << 20) | (qg << 10) | qb;
        sum_r += qr;
        sum_g += qg;
        sum_b += qb;
    }

    // Compare tetrahedral vs trilinear across a diagonal neutral + chromatic sweep
    double rms_diff = 0.0;
    for (int i = 0; i < 256; ++i) {
        Color4 sample = src[i * (FRAME_PIXELS / 256)];
        Color4 t_tet, t_tri;
        eval_tetrahedral_pixel(lut, sample, t_tet);
        eval_trilinear_pixel(lut, sample, t_tri);
        double dr = static_cast<double>(t_tet.r - t_tri.r);
        double dg = static_cast<double>(t_tet.g - t_tri.g);
        double db = static_cast<double>(t_tet.b - t_tri.b);
        rms_diff += dr * dr + dg * dg + db * db;
    }

    uint64_t h = XXH64(packed, static_cast<size_t>(FRAME_PIXELS) * sizeof(uint32_t), 0x3D7E74A2026ULL);
    uint64_t summary[4] = {
        sum_r,
        sum_g,
        sum_b,
        static_cast<uint64_t>(sqrt(rms_diff / 256.0) * 1e9 + 0.5)
    };
    h ^= XXH64(summary, sizeof(summary), h);
    return h;
}
