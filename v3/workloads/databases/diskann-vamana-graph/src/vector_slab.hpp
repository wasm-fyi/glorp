#ifndef GLORP_VECTOR_SLAB_HPP
#define GLORP_VECTOR_SLAB_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

namespace diskann {

static constexpr uint32_t VEC_DIM = 64;
static constexpr uint32_t NUM_CLUSTERS = 16;

// Memory64 aligned vector slab holding both exact dyadic float32 vectors
// (exact half-integers in [-8.0, 7.5]) and SQ8 quantized representations for
// deterministic Wasm 3.0 relaxed-SIMD distance and reranking kernels.
struct VectorSlab {
    uint32_t capacity;
    uint32_t count;
    float *f32_data;       // capacity * VEC_DIM (16-byte aligned)
    int8_t *sq8_signed;    // capacity * VEC_DIM in [-64, 63]
    int8_t *sq8_nonneg;    // capacity * VEC_DIM in [0, 127] (i7x16 domain)
    float *centroid;       // VEC_DIM
    float *bbox_min;       // VEC_DIM
    float *bbox_max;       // VEC_DIM

    void init(uint32_t max_vectors);
    void generate_clustered_corpus(uint32_t n_vectors, uint64_t seed);
    void set_vector_from_seed(uint32_t id, uint32_t cluster_id, const float *centers, uint64_t *rng);

    inline const float *vec_f32(uint32_t id) const {
        return f32_data + static_cast<size_t>(id) * VEC_DIM;
    }
    inline float *vec_f32_mut(uint32_t id) {
        return f32_data + static_cast<size_t>(id) * VEC_DIM;
    }
    inline const int8_t *vec_sq8(uint32_t id) const {
        return sq8_signed + static_cast<size_t>(id) * VEC_DIM;
    }
    inline const int8_t *vec_sq8_u7(uint32_t id) const {
        return sq8_nonneg + static_cast<size_t>(id) * VEC_DIM;
    }

    // Compute dataset centroid, bounding box (via relaxed_min/max), and true medoid ID.
    uint32_t compute_medoid(const uint8_t *deleted_mask) const;
};

// Exact deterministic Wasm 3.0 relaxed-SIMD L2 squared distance on dyadic vectors.
float l2_sq_relaxed_simd(const float *a, const float *b);

// Exact deterministic Wasm 3.0 relaxed-SIMD SQ8 dot product (b in [0, 127] i7x16 domain).
int32_t dot_sq8_relaxed_simd(const int8_t *a_i8, const int8_t *b_i7);

// Quantize a dyadic query vector into both [-64, 63] and [0, 127] SQ8 buffers.
void quantize_dyadic_vec(const float *src, int8_t *dst_i8, int8_t *dst_i7);

} // namespace diskann

#endif // GLORP_VECTOR_SLAB_HPP
