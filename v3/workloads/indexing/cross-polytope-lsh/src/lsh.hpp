#ifndef GLORP_CP_LSH_HPP
#define GLORP_CP_LSH_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp_lsh {

static constexpr int DIM = 128;
static constexpr int NUM_TABLES = 10;
static constexpr int HASH_CONCAT = 2; // k=2 concatenated cross-polytopes per table
static constexpr int NUM_BUCKETS = 4096;
static constexpr int FWHT_ROUNDS = 3;

struct Neighbor {
    uint32_t id;
    float cosine;
};

struct AxisCandidate {
    uint16_t code; // 2*axis + sign_bit in [0, 2*DIM)
    float score;   // max_abs - |y[axis]| (lower is closer to primary)
};

// Apply 3 rounds of Rademacher sign flips + Fast Walsh-Hadamard Transform (O(D log D))
void fwht_3round_rotate(const float *in_vec,
                        float *out_vec,
                        const uint32_t *sign_masks,
                        int dim);

// Extract primary cross-polytope code and top M alternative vertex codes for multi-probe
void extract_cp_probes(const float *rotated,
                       int dim,
                       AxisCandidate *out_cands,
                       int num_cands);

// Relaxed-SIMD dot product of two unit vectors of length dim (multiple of 4)
float dot_product_relaxed_simd(const float *a, const float *b, int dim);

struct HashTable {
    uint32_t *head;      // [NUM_BUCKETS] head index into entries (-1 = empty)
    uint32_t *next;      // [num_vecs] linked list next
    uint32_t *bucket_id; // [num_vecs] exact (c0, c1) code packed for collision filtering
    uint32_t sign_masks[HASH_CONCAT * FWHT_ROUNDS * DIM];
};

class CrossPolytopeIndex {
public:
    void init(const float *vectors, uint32_t num_vecs, uint64_t seed);
    uint32_t query_knn(const float *qvec,
                       uint32_t k,
                       uint32_t probes_per_table,
                       Neighbor *out_neighbors);

private:
    const float *vecs_ = nullptr;
    uint32_t num_vecs_ = 0;
    HashTable tables_[NUM_TABLES];
    uint32_t *visited_epoch_ = nullptr;
    uint32_t cur_epoch_ = 1;
};

} // namespace glorp_lsh

#endif // GLORP_CP_LSH_HPP
