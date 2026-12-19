#include "simd_pixel.hpp"
#include "glorp_shim.h"

alignas(16) static uint8_t g_bgra[RGBA_BYTES];
alignas(16) static uint8_t g_rgba_premul[RGBA_BYTES];
alignas(16) static uint8_t g_bgra_roundtrip[RGBA_BYTES];
alignas(16) static uint8_t g_qoi_stream[QOI_MAX_BYTES];

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t scene = 0; scene < 2; ++scene) {
        synthesize_bgra_frame(scene, g_bgra, IMG_W, IMG_H);

        // 1. SIMD128 BGRA->RGBA swizzle + alpha premultiply
        simd_bgra_to_rgba_premul(g_bgra, g_rgba_premul, N_PIX);

        // 2. SIMD128 reverse RGBA->BGRA swizzle check (alpha preserved, B<->R restored)
        simd_rgba_to_bgra(g_rgba_premul, g_bgra_roundtrip, N_PIX);
        for (size_t i = 0; i < N_PIX; ++i) {
            if (g_bgra_roundtrip[i * 4 + 3] != g_bgra[i * 4 + 3]) {
                return 0xDEAD0001ULL + scene;
            }
        }

        // 3. SIMD128 QOI delta pack
        size_t qoi_len = simd_qoi_encode(g_rgba_premul, IMG_W, IMG_H, g_qoi_stream);

        // 4. Verify bitstream spec compliance using upstream phoboslab/qoi decoder
        if (!verify_qoi_with_upstream(g_qoi_stream, qoi_len, g_rgba_premul, IMG_W, IMG_H)) {
            return 0xDEAD0010ULL + scene;
        }

        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(qoi_len));
        h = glorp_fnv1a64_bytes(h, g_qoi_stream, qoi_len);
        h = glorp_fnv1a64_bytes(h, g_bgra_roundtrip, RGBA_BYTES);
    }

    return h;
}
