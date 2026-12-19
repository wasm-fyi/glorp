#include "pyramid.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

using namespace lp;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr int N0 = BASE_W * BASE_H;
    Pixel4f *img_a   = static_cast<Pixel4f *>(glorp_malloc(N0 * sizeof(Pixel4f)));
    Pixel4f *img_b   = static_cast<Pixel4f *>(glorp_malloc(N0 * sizeof(Pixel4f)));
    Pixel4f *mask    = static_cast<Pixel4f *>(glorp_malloc(N0 * sizeof(Pixel4f)));
    Pixel4f *blended = static_cast<Pixel4f *>(glorp_malloc(N0 * sizeof(Pixel4f)));
    Pixel4f *scratch = static_cast<Pixel4f *>(glorp_malloc(3 * N0 * sizeof(Pixel4f)));
    uint8_t *rgba8   = static_cast<uint8_t *>(glorp_malloc(N0 * 4));

    Pyramid gp_a, gp_b, gp_m, lp_a, lp_b, lp_out;
    alloc_pyramid(gp_a);
    alloc_pyramid(gp_b);
    alloc_pyramid(gp_m);
    alloc_pyramid(lp_a);
    alloc_pyramid(lp_b);
    alloc_pyramid(lp_out);

    uint64_t acc = glorp_fnv1a64_init();
    const v128_t lo = wasm_f32x4_splat(0.0f);
    const v128_t hi = wasm_f32x4_splat(255.0f);
    const v128_t half = wasm_f32x4_splat(0.5f);

    for (uint32_t variant = 0; variant < 2; variant++) {
        generate_exposure_pair(img_a, img_b, mask, variant);

        build_gaussian_pyramid(img_a, gp_a, scratch);
        build_gaussian_pyramid(img_b, gp_b, scratch);
        build_gaussian_pyramid(mask,  gp_m, scratch);

        build_laplacian_pyramid(gp_a, lp_a, scratch);
        build_laplacian_pyramid(gp_b, lp_b, scratch);

        blend_laplacian_pyramids(lp_a, lp_b, gp_m, lp_out);
        collapse_laplacian_pyramid(lp_out, blended, scratch);

        for (int i = 0; i < N0; i++) {
            v128_t px = wasm_v128_load(&blended[i]);
            v128_t clamped = wasm_f32x4_min(wasm_f32x4_max(px, lo), hi);
            v128_t qi = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(clamped, half));
            rgba8[i * 4 + 0] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 0));
            rgba8[i * 4 + 1] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 1));
            rgba8[i * 4 + 2] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 2));
            rgba8[i * 4 + 3] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 3));
        }

        uint64_t h = XXH64(rgba8, N0 * 4, 0x4C50424C454E44ULL ^ variant);
        acc = glorp_fnv1a64_u64(acc, h);
    }

    return acc;
}
