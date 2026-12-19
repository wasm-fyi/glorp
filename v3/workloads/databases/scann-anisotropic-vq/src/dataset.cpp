#include "scann.hpp"
#include <math.h>
#include <string.h>

namespace scann {

static inline float rand_uniform_signed(uint64_t &rng) {
  uint64_t v = glorp_splitmix64(&rng);
  int32_t s = static_cast<int32_t>((v >> 40) & 0xFFFF) - 32768;
  return static_cast<float>(s) / 32768.0f;
}

static void normalize_vec(float *v, int d) {
  float ss = 0.0f;
  for (int i = 0; i < d; i++) {
    ss += v[i] * v[i];
  }
  float inv = (ss > 1e-12f) ? (1.0f / sqrtf(ss)) : 1.0f;
  for (int i = 0; i < d; i++) {
    v[i] *= inv;
  }
}

void build_dataset(Dataset &ds) {
  uint64_t rng = 0x5CA99A0120261218ULL;

  // 1. Synthesize 16 well-separated coarse partition centers on the unit sphere
  for (int p = 0; p < NUM_PARTITIONS; p++) {
    for (int d = 0; d < DIM; d++) {
      float base = rand_uniform_signed(rng) * 0.6f;
      if ((d % NUM_PARTITIONS) == p) base += 1.4f;
      ds.part_centers[p][d] = base;
    }
    normalize_vec(ds.part_centers[p], DIM);
  }

  // 2. Synthesize 1,536 normalized database vectors clustered around partition centers
  for (int i = 0; i < NUM_VECTORS; i++) {
    uint32_t p = static_cast<uint32_t>(i % NUM_PARTITIONS);
    ds.part_ids[i] = p;
    for (int d = 0; d < DIM; d++) {
      float noise = rand_uniform_signed(rng) * 0.28f;
      ds.vectors[i][d] = ds.part_centers[p][d] + noise;
    }
    normalize_vec(ds.vectors[i], DIM);
    float n2 = 0.0f;
    for (int d = 0; d < DIM; d++) n2 += ds.vectors[i][d] * ds.vectors[i][d];
    ds.inv_norms[i] = (n2 > 1e-12f) ? (1.0f / n2) : 1.0f;
  }

  // 3. Synthesize 32 query vectors and compute exact MIPS ground truth top-10
  for (int q = 0; q < NUM_QUERIES; q++) {
    int p = q % NUM_PARTITIONS;
    for (int d = 0; d < DIM; d++) {
      ds.queries[q][d] = ds.part_centers[p][d] + rand_uniform_signed(rng) * 0.20f;
    }
    normalize_vec(ds.queries[q], DIM);

    float best_s[TOP_K];
    uint32_t best_id[TOP_K];
    for (int k = 0; k < TOP_K; k++) {
      best_s[k] = -1e9f;
      best_id[k] = 0;
    }

    for (int i = 0; i < NUM_VECTORS; i++) {
      float dot = 0.0f;
      for (int d = 0; d < DIM; d++) {
        dot += ds.queries[q][d] * ds.vectors[i][d];
      }
      if (dot > best_s[TOP_K - 1]) {
        int pos = TOP_K - 1;
        while (pos > 0 && dot > best_s[pos - 1]) {
          best_s[pos] = best_s[pos - 1];
          best_id[pos] = best_id[pos - 1];
          pos--;
        }
        best_s[pos] = dot;
        best_id[pos] = static_cast<uint32_t>(i);
      }
    }
    for (int k = 0; k < TOP_K; k++) {
      ds.gt_top10[q][k] = best_id[k];
    }
  }
}

} // namespace scann
