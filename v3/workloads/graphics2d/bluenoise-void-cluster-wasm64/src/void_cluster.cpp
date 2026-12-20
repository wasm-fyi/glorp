#include "void_cluster.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace bluenoise {

static float* alloc_aligned_f32(size_t count) {
    uintptr_t raw = reinterpret_cast<uintptr_t>(glorp_malloc(count * sizeof(float) + 16));
    uintptr_t aligned = (raw + 15u) & ~uintptr_t(15u);
    return reinterpret_cast<float*>(aligned);
}

void init_context(BlueNoiseContext* ctx, float sigma) {
    ctx->kernel = alloc_aligned_f32(TILE_N);
    ctx->energy = alloc_aligned_f32(TILE_N);
    ctx->init_energy = alloc_aligned_f32(TILE_N);
    ctx->bin = static_cast<uint8_t*>(glorp_calloc(TILE_N, sizeof(uint8_t)));
    ctx->init_bin = static_cast<uint8_t*>(glorp_calloc(TILE_N, sizeof(uint8_t)));
    ctx->rank = static_cast<uint16_t*>(glorp_calloc(TILE_N, sizeof(uint16_t)));
    ctx->dither8 = static_cast<uint8_t*>(glorp_calloc(TILE_N, sizeof(uint8_t)));

    const float inv_2s2 = 1.0f / (2.0f * sigma * sigma);
    for (int dy = 0; dy < TILE_H; ++dy) {
        int wy = (dy <= TILE_H / 2) ? dy : (TILE_H - dy);
        for (int dx = 0; dx < TILE_W; ++dx) {
            int wx = (dx <= TILE_W / 2) ? dx : (TILE_W - dx);
            float d2 = static_cast<float>(wx * wx + wy * wy);
            ctx->kernel[dy * TILE_W + dx] = expf(-d2 * inv_2s2);
        }
    }
}

// SIMD128 toroidal energy update: energy[q] += sign * kernel[(qy - py) mod H, (qx - px) mod W]
// Because TILE_W == 64 is a power of 2 and 16-byte aligned, each row's wrapped kernel slice
// is split at split_x = (TILE_W - px) & 63, or more simply we assemble a shifted row or
// read unaligned 4-float loads from a double-wide kernel row.
// Here we pre-rotate? Even faster: iterate rows, split at (64 - px) or use unaligned load on
// a 2x-tiled kernel row? Keeping kernel 64x64 and doing 2 slices per row with scalar tail or
// unaligned 128-bit load if we align? Actually for general px, dx = (x - px) & 63.
// If we store a 2*TILE_W wide kernel (64 rows of 128 floats), row r starts at r*128 + (64 - px)!
// Wait: we can do unaligned wasm_v128_load on kernel2x directly! Let's check:
// For qx in 0..63, (qx - px) & 63 == (qx + (64 - px)) & 63.
// Wait: if we have a 128-float row krow[0..127] where krow[x] = kernel[row, x & 63],
// then for qx = 0..63, krow[qx + (64 - px)] IS exact for all qx in 0..63!
static void add_energy_simd(float* __restrict__ energy, const float* __restrict__ kernel, int px, int py, float sign) {
    alignas(16) float row_dbl[TILE_W * 2];
    const v128_t vsign = wasm_f32x4_splat(sign);
    const int x_off = (TILE_W - px) & (TILE_W - 1);

    for (int qy = 0; qy < TILE_H; ++qy) {
        const int ky = (qy - py) & (TILE_H - 1);
        const float* krow = kernel + ky * TILE_W;
        // Duplicate 64 floats into row_dbl[0..127] using SIMD128 aligned loads/stores
        for (int x = 0; x < TILE_W; x += 4) {
            v128_t kv = wasm_v128_load(krow + x);
            wasm_v128_store(row_dbl + x, kv);
            wasm_v128_store(row_dbl + TILE_W + x, kv);
        }
        float* erow = energy + qy * TILE_W;
        const float* ksrc = row_dbl + x_off;
        for (int qx = 0; qx < TILE_W; qx += 4) {
            v128_t ev = wasm_v128_load(erow + qx);
            v128_t kv = wasm_v128_load(ksrc + qx); // unaligned load supported cleanly by Wasm SIMD128
            ev = wasm_f32x4_add(ev, wasm_f32x4_mul(vsign, kv));
            wasm_v128_store(erow + qx, ev);
        }
    }
}

static int find_tightest_cluster(const float* energy, const uint8_t* bin, uint64_t tie_salt) {
    float best_e = -1.0e30f;
    int best_idx = -1;
    uint32_t best_tie = 0;
    for (int i = 0; i < TILE_N; ++i) {
        if (!bin[i]) continue;
        float e = energy[i];
        uint32_t tie = static_cast<uint32_t>((static_cast<uint64_t>(i) * 2654435761ULL) ^ tie_salt);
        if (e > best_e || (e == best_e && tie < best_tie)) {
            best_e = e;
            best_idx = i;
            best_tie = tie;
        }
    }
    return best_idx;
}

static int find_largest_void(const float* energy, const uint8_t* bin, uint64_t tie_salt) {
    float best_e = 1.0e30f;
    int best_idx = -1;
    uint32_t best_tie = 0;
    for (int i = 0; i < TILE_N; ++i) {
        if (bin[i]) continue;
        float e = energy[i];
        uint32_t tie = static_cast<uint32_t>((static_cast<uint64_t>(i) * 2246822519ULL) ^ tie_salt);
        if (e < best_e || (e == best_e && tie < best_tie)) {
            best_e = e;
            best_idx = i;
            best_tie = tie;
        }
    }
    return best_idx;
}

void build_initial_binary_pattern(BlueNoiseContext* ctx, int initial_ones, uint64_t seed) {
    memset(ctx->bin, 0, TILE_N);
    memset(ctx->energy, 0, TILE_N * sizeof(float));

    uint64_t rng = seed;
    int placed = 0;
    while (placed < initial_ones) {
        int idx = static_cast<int>(glorp_splitmix64(&rng) & static_cast<uint64_t>(TILE_N - 1));
        if (ctx->bin[idx]) continue;
        ctx->bin[idx] = 1;
        add_energy_simd(ctx->energy, ctx->kernel, idx & (TILE_W - 1), idx >> 6, 1.0f);
        placed++;
    }

    // Ulichney relaxation: move tightest cluster to largest void until convergence
    for (int iter = 0; iter < 1024; ++iter) {
        int cluster_idx = find_tightest_cluster(ctx->energy, ctx->bin, static_cast<uint64_t>(iter));
        ctx->bin[cluster_idx] = 0;
        add_energy_simd(ctx->energy, ctx->kernel, cluster_idx & 63, cluster_idx >> 6, -1.0f);

        int void_idx = find_largest_void(ctx->energy, ctx->bin, static_cast<uint64_t>(iter));
        if (void_idx == cluster_idx) {
            ctx->bin[cluster_idx] = 1;
            add_energy_simd(ctx->energy, ctx->kernel, cluster_idx & 63, cluster_idx >> 6, 1.0f);
            break;
        }
        ctx->bin[void_idx] = 1;
        add_energy_simd(ctx->energy, ctx->kernel, void_idx & 63, void_idx >> 6, 1.0f);
    }

    memcpy(ctx->init_bin, ctx->bin, TILE_N);
    memcpy(ctx->init_energy, ctx->energy, TILE_N * sizeof(float));
}

void run_void_and_cluster(BlueNoiseContext* ctx, int initial_ones) {
    // Phase 1: Remove initial ones in order of tightest cluster -> ranks [initial_ones - 1 .. 0]
    memcpy(ctx->bin, ctx->init_bin, TILE_N);
    memcpy(ctx->energy, ctx->init_energy, TILE_N * sizeof(float));
    for (int r = initial_ones - 1; r >= 0; --r) {
        int p = find_tightest_cluster(ctx->energy, ctx->bin, static_cast<uint64_t>(r) * 131ULL);
        ctx->bin[p] = 0;
        ctx->rank[p] = static_cast<uint16_t>(r);
        add_energy_simd(ctx->energy, ctx->kernel, p & 63, p >> 6, -1.0f);
    }

    // Phase 2: Fill voids from initial pattern up to half density -> ranks [initial_ones .. TILE_N/2 - 1]
    memcpy(ctx->bin, ctx->init_bin, TILE_N);
    memcpy(ctx->energy, ctx->init_energy, TILE_N * sizeof(float));
    const int half_n = TILE_N / 2;
    for (int r = initial_ones; r < half_n; ++r) {
        int p = find_largest_void(ctx->energy, ctx->bin, static_cast<uint64_t>(r) * 257ULL);
        ctx->bin[p] = 1;
        ctx->rank[p] = static_cast<uint16_t>(r);
        add_energy_simd(ctx->energy, ctx->kernel, p & 63, p >> 6, 1.0f);
    }

    // Phase 3: Invert majority pattern (find tightest cluster of zeros) -> ranks [TILE_N/2 .. TILE_N - 1]
    // Energy of inverted binary pattern (1 - bin) is (total_kernel_sum - energy).
    float kernel_sum = 0.0f;
    for (int i = 0; i < TILE_N; ++i) kernel_sum += ctx->kernel[i];
    const v128_t vksum = wasm_f32x4_splat(kernel_sum);
    for (int i = 0; i < TILE_N; i += 4) {
        v128_t ev = wasm_v128_load(ctx->energy + i);
        wasm_v128_store(ctx->energy + i, wasm_f32x4_sub(vksum, ev));
    }
    for (int i = 0; i < TILE_N; ++i) {
        ctx->bin[i] = static_cast<uint8_t>(1u - ctx->bin[i]);
    }

    for (int r = half_n; r < TILE_N; ++r) {
        int p = find_tightest_cluster(ctx->energy, ctx->bin, static_cast<uint64_t>(r) * 521ULL);
        ctx->bin[p] = 0;
        ctx->rank[p] = static_cast<uint16_t>(r);
        add_energy_simd(ctx->energy, ctx->kernel, p & 63, p >> 6, -1.0f);
    }

    // Build 8-bit dither threshold LUT using saturating float-to-int
    const v128_t vscale = wasm_f32x4_splat(255.0f / static_cast<float>(TILE_N - 1));
    const v128_t vhalf = wasm_f32x4_splat(0.5f);
    for (int i = 0; i < TILE_N; i += 4) {
        v128_t rv = wasm_f32x4_make(
            static_cast<float>(ctx->rank[i + 0]),
            static_cast<float>(ctx->rank[i + 1]),
            static_cast<float>(ctx->rank[i + 2]),
            static_cast<float>(ctx->rank[i + 3])
        );
        v128_t qf = wasm_f32x4_add(wasm_f32x4_mul(rv, vscale), vhalf);
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(qf);
        ctx->dither8[i + 0] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 0));
        ctx->dither8[i + 1] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 1));
        ctx->dither8[i + 2] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 2));
        ctx->dither8[i + 3] = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 3));
    }
}

bool verify_rank_permutation(const BlueNoiseContext* ctx) {
    uint8_t* seen = static_cast<uint8_t*>(glorp_calloc(TILE_N, sizeof(uint8_t)));
    bool ok = true;
    for (int i = 0; i < TILE_N; ++i) {
        uint16_t r = ctx->rank[i];
        if (r >= TILE_N || seen[r] != 0) {
            ok = false;
            break;
        }
        seen[r] = 1;
    }
    glorp_free(seen);
    return ok;
}

} // namespace bluenoise
