#include "vector_slab.hpp"
#include "glorp_shim.h"

namespace diskann {

static inline float hsum_f32x4(v128_t v) {
    return wasm_f32x4_extract_lane(v, 0) +
           wasm_f32x4_extract_lane(v, 1) +
           wasm_f32x4_extract_lane(v, 2) +
           wasm_f32x4_extract_lane(v, 3);
}

static inline int32_t hsum_i32x4(v128_t v) {
    return wasm_i32x4_extract_lane(v, 0) +
           wasm_i32x4_extract_lane(v, 1) +
           wasm_i32x4_extract_lane(v, 2) +
           wasm_i32x4_extract_lane(v, 3);
}

float l2_sq_relaxed_simd(const float *a, const float *b) {
    v128_t acc0 = wasm_f32x4_splat(0.0f);
    v128_t acc1 = wasm_f32x4_splat(0.0f);

    for (uint32_t d = 0; d < VEC_DIM; d += 8) {
        v128_t va0 = wasm_v128_load(a + d);
        v128_t vb0 = wasm_v128_load(b + d);
        v128_t diff0 = wasm_f32x4_sub(va0, vb0);
        acc0 = wasm_f32x4_relaxed_madd(diff0, diff0, acc0);

        v128_t va1 = wasm_v128_load(a + d + 4);
        v128_t vb1 = wasm_v128_load(b + d + 4);
        v128_t diff1 = wasm_f32x4_sub(va1, vb1);
        acc1 = wasm_f32x4_relaxed_madd(diff1, diff1, acc1);
    }

    return hsum_f32x4(wasm_f32x4_add(acc0, acc1));
}

int32_t dot_sq8_relaxed_simd(const int8_t *a_i8, const int8_t *b_i7) {
    v128_t acc = wasm_i32x4_splat(0);
    for (uint32_t d = 0; d < VEC_DIM; d += 16) {
        v128_t va = wasm_v128_load(a_i8 + d);
        v128_t vb = wasm_v128_load(b_i7 + d);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(va, vb, acc);
    }
    return hsum_i32x4(acc);
}

void quantize_dyadic_vec(const float *src, int8_t *dst_i8, int8_t *dst_i7) {
    // src values are exact half-integers in [-8.0, 7.5], so 2*src is an integer in [-16, 15].
    for (uint32_t d = 0; d < VEC_DIM; d++) {
        int32_t q = static_cast<int32_t>(src[d] * 2.0f);
        if (q < -32) q = -32;
        if (q > 31) q = 31;
        dst_i8[d] = static_cast<int8_t>(q * 2);        // [-64, 62]
        dst_i7[d] = static_cast<int8_t>((q + 32) * 2); // [0, 126] in i7x16 domain
    }
}

void VectorSlab::init(uint32_t max_vectors) {
    capacity = max_vectors;
    count = 0;
    f32_data   = static_cast<float *>(glorp_malloc(static_cast<size_t>(max_vectors) * VEC_DIM * sizeof(float)));
    sq8_signed = static_cast<int8_t *>(glorp_malloc(static_cast<size_t>(max_vectors) * VEC_DIM * sizeof(int8_t)));
    sq8_nonneg = static_cast<int8_t *>(glorp_malloc(static_cast<size_t>(max_vectors) * VEC_DIM * sizeof(int8_t)));
    centroid   = static_cast<float *>(glorp_malloc(VEC_DIM * sizeof(float)));
    bbox_min   = static_cast<float *>(glorp_malloc(VEC_DIM * sizeof(float)));
    bbox_max   = static_cast<float *>(glorp_malloc(VEC_DIM * sizeof(float)));
}

void VectorSlab::set_vector_from_seed(uint32_t id, uint32_t cluster_id, const float *centers, uint64_t *rng) {
    float *dst = vec_f32_mut(id);
    const float *c = centers + static_cast<size_t>(cluster_id) * VEC_DIM;

    for (uint32_t d = 0; d < VEC_DIM; d++) {
        uint64_t r = glorp_splitmix64(rng);
        // Discrete triangular-like perturbation in [-5, +5] half-steps => [-2.5, +2.5]
        int32_t p1 = static_cast<int32_t>(r % 6u) - 2;
        int32_t p2 = static_cast<int32_t>((r >> 16) % 6u) - 3;
        int32_t base_half = static_cast<int32_t>(c[d] * 2.0f);
        int32_t val_half = base_half + p1 + p2;
        if (val_half < -16) val_half = -16;
        if (val_half > 15) val_half = 15;
        // Avoid -0.0f cleanly: val_half == 0 => +0.0f
        dst[d] = (val_half == 0) ? 0.0f : (static_cast<float>(val_half) * 0.5f);
    }

    quantize_dyadic_vec(dst, sq8_signed + static_cast<size_t>(id) * VEC_DIM,
                        sq8_nonneg + static_cast<size_t>(id) * VEC_DIM);
}

void VectorSlab::generate_clustered_corpus(uint32_t n_vectors, uint64_t seed) {
    count = n_vectors;
    uint64_t rng = seed;

    // Synthesize 16 well-separated cluster centers on the exact half-integer lattice [-5.5, +5.5]
    float *centers = static_cast<float *>(glorp_malloc(NUM_CLUSTERS * VEC_DIM * sizeof(float)));
    for (uint32_t k = 0; k < NUM_CLUSTERS; k++) {
        for (uint32_t d = 0; d < VEC_DIM; d++) {
            uint64_t r = glorp_splitmix64(&rng);
            int32_t h = static_cast<int32_t>(r % 23u) - 11; // [-11, +11] -> [-5.5, +5.5]
            centers[k * VEC_DIM + d] = (h == 0) ? 0.0f : (static_cast<float>(h) * 0.5f);
        }
    }

    for (uint32_t i = 0; i < n_vectors; i++) {
        uint32_t cid = static_cast<uint32_t>(glorp_splitmix64(&rng) % NUM_CLUSTERS);
        set_vector_from_seed(i, cid, centers, &rng);
    }

    glorp_free(centers);
}

uint32_t VectorSlab::compute_medoid(const uint8_t *deleted_mask) const {
    // Accumulate exact integer-scaled centroid (multiplied by 2) to guarantee bit-exactness,
    // while computing bounding box with relaxed-SIMD min/max (on strictly non-NaN, +0.0f values).
    int64_t sum_half[VEC_DIM];
    for (uint32_t d = 0; d < VEC_DIM; d++) {
        sum_half[d] = 0;
        bbox_min[d] = 64.0f;
        bbox_max[d] = -64.0f;
    }

    uint32_t active = 0;
    for (uint32_t i = 0; i < count; i++) {
        if (deleted_mask && deleted_mask[i]) continue;
        active++;
        const float *v = vec_f32(i);
        for (uint32_t d = 0; d < VEC_DIM; d += 4) {
            v128_t vv = wasm_v128_load(v + d);
            v128_t bmin = wasm_v128_load(bbox_min + d);
            v128_t bmax = wasm_v128_load(bbox_max + d);
            // Add +16.0f shift so all lanes are strictly positive (> 0.0f, zero -0.0 ambiguity)
            v128_t shift = wasm_f32x4_splat(16.0f);
            v128_t nmin = wasm_f32x4_sub(wasm_f32x4_relaxed_min(wasm_f32x4_add(bmin, shift),
                                                                wasm_f32x4_add(vv, shift)), shift);
            v128_t nmax = wasm_f32x4_sub(wasm_f32x4_relaxed_max(wasm_f32x4_add(bmax, shift),
                                                                wasm_f32x4_add(vv, shift)), shift);
            wasm_v128_store(bbox_min + d, nmin);
            wasm_v128_store(bbox_max + d, nmax);
        }
        for (uint32_t d = 0; d < VEC_DIM; d++) {
            sum_half[d] += static_cast<int64_t>(v[d] * 2.0f);
        }
    }

    if (active == 0) return 0;

    // Snap centroid to exact half-integer lattice so L2 distances to centroid remain exact!
    for (uint32_t d = 0; d < VEC_DIM; d++) {
        int64_t avg_half = sum_half[d] / static_cast<int64_t>(active);
        centroid[d] = (avg_half == 0) ? 0.0f : (static_cast<float>(avg_half) * 0.5f);
    }

    uint32_t best_id = 0;
    float best_dist = 1e30f;
    for (uint32_t i = 0; i < count; i++) {
        if (deleted_mask && deleted_mask[i]) continue;
        float dist = l2_sq_relaxed_simd(vec_f32(i), centroid);
        if (dist < best_dist || (dist == best_dist && i < best_id)) {
            best_dist = dist;
            best_id = i;
        }
    }
    return best_id;
}

} // namespace diskann
