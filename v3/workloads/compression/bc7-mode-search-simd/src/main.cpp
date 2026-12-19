#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "bc7_tables.hpp"
#include "bc7_simd.hpp"
#include "bc7_codec.hpp"

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

inline uint8_t clamp_u8(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return static_cast<uint8_t>(v);
}

void generate_texture_tile(uint8_t* rgba, int w, int h, int kind, int seed) {
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            float fx = static_cast<float>(x) / static_cast<float>(w);
            float fy = static_cast<float>(y) / static_cast<float>(h);
            uint8_t* px = rgba + (y * w + x) * 4;
            if (kind == 0) {
                // Opaque terrain/normal-style texture using stb_perlin_fbm
                float n1 = stb_perlin_fbm_noise3(fx * 5.0f + seed, fy * 5.0f, 0.35f, 2.0f, 0.5f, 4);
                float n2 = stb_perlin_turbulence_noise3(fx * 3.5f, fy * 3.5f + seed, 0.7f, 2.0f, 0.5f, 3);
                int r = static_cast<int>(128.0f + 95.0f * n1 + 25.0f * (fx - 0.5f));
                int g = static_cast<int>(128.0f + 85.0f * n2 - 20.0f * (fy - 0.5f));
                int b = static_cast<int>(140.0f + 70.0f * (n1 - n2));
                if (((x / 8) + (y / 8)) % 2 == 0) {
                    r += 18;
                    g -= 12;
                }
                px[0] = clamp_u8(r);
                px[1] = clamp_u8(g);
                px[2] = clamp_u8(b);
                px[3] = 255;
            } else {
                // Alpha-blended synthetic UI/foliage atlas with sharp edges and alpha gradients
                float n = stb_perlin_fbm_noise3(fx * 6.0f, fy * 6.0f, 1.25f + seed, 2.0f, 0.5f, 3);
                bool stripe = ((x + y) & 7) < 3;
                int r = stripe ? 230 : static_cast<int>(90.0f + 110.0f * fx + 40.0f * n);
                int g = stripe ? 64  : static_cast<int>(110.0f + 100.0f * fy - 35.0f * n);
                int b = stripe ? 42  : static_cast<int>(180.0f - 90.0f * fx + 50.0f * n);
                int a = static_cast<int>(32.0f + 215.0f * (0.5f + 0.5f * n));
                if (x >= 8 && x < 24 && y >= 8 && y < 24) a = 240;
                px[0] = clamp_u8(r);
                px[1] = clamp_u8(g);
                px[2] = clamp_u8(b);
                px[3] = clamp_u8(a);
            }
        }
    }
}

void extract_block_4x4(const uint8_t* img, int stride, int bx, int by, uint8_t block64[64]) {
    for (int py = 0; py < 4; py++) {
        const uint8_t* src = img + ((by * 4 + py) * stride + bx * 4) * 4;
        memcpy(block64 + py * 16, src, 16);
    }
}

void scatter_block_4x4(const uint8_t block64[64], uint8_t* img, int stride, int bx, int by) {
    for (int py = 0; py < 4; py++) {
        uint8_t* dst = img + ((by * 4 + py) * stride + bx * 4) * 4;
        memcpy(dst, block64 + py * 16, 16);
    }
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    constexpr int W = 32;
    constexpr int H = 32;
    constexpr int BX = W / 4;
    constexpr int BY = H / 4;
    constexpr int NUM_BLOCKS = BX * BY;

    uint8_t* src_img = new uint8_t[W * H * 4];
    uint8_t* dec_img = new uint8_t[W * H * 4];
    uint8_t* compressed = new uint8_t[NUM_BLOCKS * 16];

    bc7::EncodeStats stats{};
    uint64_t acc_hash = glorp_fnv1a64_init();

    // Verify extended-const table end addresses match expectations
    const uintptr_t p2_span = bc7::kPart2TableEndAddr - reinterpret_cast<uintptr_t>(bc7::kPartition2);
    const uintptr_t p3_span = bc7::kPart3TableEndAddr - reinterpret_cast<uintptr_t>(bc7::kPartition3);
    if (p2_span != 1024 || p3_span != 1024) {
        return 0xDEAD0001ULL;
    }
    acc_hash = glorp_fnv1a64_u64(acc_hash, static_cast<uint64_t>(p2_span + p3_span));

    for (int tile = 0; tile < 2; tile++) {
        generate_texture_tile(src_img, W, H, tile, tile * 7 + 3);
        memset(dec_img, 0, W * H * 4);
        memset(compressed, 0, NUM_BLOCKS * 16);

        for (int by = 0; by < BY; by++) {
            for (int bx = 0; bx < BX; bx++) {
                uint8_t orig64[64];
                uint8_t bc7_blk[16];
                uint8_t dec64[64];

                extract_block_4x4(src_img, W, bx, by, orig64);
                bc7::BlockResult res = bc7::encode_block_all_modes(orig64, bc7_blk);
                bc7::decode_block(bc7_blk, dec64);

                uint32_t verify_ssd = bc7::block_ssd_relaxed(orig64, dec64);
                if (verify_ssd != res.ssd) {
                    return 0xDEAD0002ULL;
                }

                stats.mode_counts[res.mode]++;
                stats.total_ssd += res.ssd;

                memcpy(compressed + (by * BX + bx) * 16, bc7_blk, 16);
                scatter_block_4x4(dec64, dec_img, W, bx, by);
            }
        }

        uint64_t h_bc7 = XXH64(compressed, NUM_BLOCKS * 16, 0xBC700001ULL + tile);
        uint64_t h_dec = XXH64(dec_img, W * H * 4, 0xBC7DEC01ULL + tile);
        acc_hash = glorp_fnv1a64_u64(acc_hash, h_bc7);
        acc_hash = glorp_fnv1a64_u64(acc_hash, h_dec);
    }

    for (int m = 0; m < 8; m++) {
        acc_hash = glorp_fnv1a64_u64(acc_hash, stats.mode_counts[m]);
    }
    acc_hash = glorp_fnv1a64_u64(acc_hash, stats.total_ssd);

    delete[] compressed;
    delete[] dec_img;
    delete[] src_img;

    return acc_hash;
}
