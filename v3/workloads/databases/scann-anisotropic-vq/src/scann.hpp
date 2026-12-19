#pragma once
#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

namespace scann {

static constexpr int DIM = 64;
static constexpr int SUBSPACES = 16;   // M = 16 subspaces
static constexpr int SUB_DIM = 4;      // d_sub = 4 floats per subspace
static constexpr int NUM_CODES = 16;   // 4-bit PQ (16 centroids per subspace)
static constexpr int NUM_VECTORS = 1536;
static constexpr int NUM_PARTITIONS = 16;
static constexpr int NUM_QUERIES = 32;
static constexpr int NPROBE = 4;
static constexpr int RERANK_K = 48;
static constexpr int TOP_K = 10;

struct Dataset {
  float vectors[NUM_VECTORS][DIM];
  float inv_norms[NUM_VECTORS];
  float queries[NUM_QUERIES][DIM];
  uint32_t part_ids[NUM_VECTORS];
  float part_centers[NUM_PARTITIONS][DIM];
  uint32_t gt_top10[NUM_QUERIES][TOP_K];
};

struct AvqCodebook {
  // Codebook centroids: [subspace][centroid_id][sub_dim]
  float centroids[SUBSPACES][NUM_CODES][SUB_DIM];
  // 4-bit codes per vector: [vec_id][subspace] (0..15)
  uint8_t codes[NUM_VECTORS][SUBSPACES];
  float h_parallel;
  float h_orthogonal;
  double total_aniso_loss;
  double total_iso_loss;
};

struct PartitionSlice {
  uint32_t offset;
  uint32_t count;
};

struct FastScanIndex {
  // Vectors reordered by partition for sequential SIMD scanning
  uint32_t perm_ids[NUM_VECTORS];
  // Packed 4-bit codes grouped by partition: [perm_idx][16 subspaces]
  uint8_t packed_codes[NUM_VECTORS][SUBSPACES];
  PartitionSlice slices[NUM_PARTITIONS];
};

struct Candidate {
  uint32_t doc_id;
  int32_t approx_score;
  float exact_score;
};

struct SearchStats {
  uint32_t total_candidates_scored;
  uint32_t total_reranked;
  uint32_t recall_hits;
  uint32_t recall_total;
};

void build_dataset(Dataset &ds);
void compute_anisotropic_weights(float threshold_t, float &h_par, float &h_orth);
void train_avq_codebooks(const Dataset &ds, AvqCodebook &cb);
void build_fastscan_index(const Dataset &ds, const AvqCodebook &cb, FastScanIndex &idx);
void search_batch(
    const Dataset &ds,
    const AvqCodebook &cb,
    const FastScanIndex &idx,
    Candidate out_top[NUM_QUERIES][TOP_K],
    SearchStats &stats);

} // namespace scann
