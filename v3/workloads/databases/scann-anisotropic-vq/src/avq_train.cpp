#include "scann.hpp"
#include <math.h>
#include <string.h>

namespace scann {

/**
 * Computes ScaNN anisotropic parallel vs orthogonal residual weights
 * following Guo et al. (ICML 2020) for threshold T on unit-norm vectors:
 *   h_parallel / h_orthogonal = (d - 1) * T^2 / (1 - T^2)
 */
void compute_anisotropic_weights(float threshold_t, float &h_par, float &h_orth) {
  float t2 = threshold_t * threshold_t;
  float denom = 1.0f - t2;
  if (denom < 0.05f) denom = 0.05f;
  h_orth = 1.0f;
  h_par = (static_cast<float>(DIM - 1) * t2) / denom;
  if (h_par < 1.0f) h_par = 1.0f;
}

static void assign_codes_anisotropic(
    const Dataset &ds,
    AvqCodebook &cb,
    float x_tilde[NUM_VECTORS][DIM]) {
  // Coordinate-descent subspace assignment minimizing anisotropic loss:
  // For each subspace m, evaluate all 16 candidate centroids considering
  // parallel residual weight h_par along vector x_i.
  for (int i = 0; i < NUM_VECTORS; i++) {
    const float *x = ds.vectors[i];
    const float inv_n2 = ds.inv_norms[i];

    // Current global residual dot with x: r_dot_x = sum_d (x[d] - x_tilde[d]) * x[d]
    float base_r_dot_x = 0.0f;
    for (int d = 0; d < DIM; d++) {
      base_r_dot_x += (x[d] - x_tilde[i][d]) * x[d];
    }

    for (int m = 0; m < SUBSPACES; m++) {
      const int off = m * SUB_DIM;
      // Subtract current subspace m's contribution to r_dot_x
      float old_sub_dot = 0.0f;
      for (int s = 0; s < SUB_DIM; s++) {
        old_sub_dot += (x[off + s] - x_tilde[i][off + s]) * x[off + s];
      }
      float other_r_dot_x = base_r_dot_x - old_sub_dot;

      uint8_t best_c = 0;
      float best_cost = 1e30f;

      for (int c = 0; c < NUM_CODES; c++) {
        const float *cent = cb.centroids[m][c];
        float sub_l2 = 0.0f;
        float sub_dot = 0.0f;
        for (int s = 0; s < SUB_DIM; s++) {
          float diff = x[off + s] - cent[s];
          sub_l2 += diff * diff;
          sub_dot += diff * x[off + s];
        }
        float total_r_dot_x = other_r_dot_x + sub_dot;
        // Parallel residual energy increment proportional to (r . x)^2 / ||x||^2
        float par_energy = (total_r_dot_x * total_r_dot_x) * inv_n2;
        float cost = cb.h_orthogonal * sub_l2 + (cb.h_parallel - cb.h_orthogonal) * par_energy * 0.25f;
        if (cost < best_cost) {
          best_cost = cost;
          best_c = static_cast<uint8_t>(c);
        }
      }

      cb.codes[i][m] = best_c;
      float new_sub_dot = 0.0f;
      for (int s = 0; s < SUB_DIM; s++) {
        x_tilde[i][off + s] = cb.centroids[m][best_c][s];
        new_sub_dot += (x[off + s] - x_tilde[i][off + s]) * x[off + s];
      }
      base_r_dot_x = other_r_dot_x + new_sub_dot;
    }
  }
}

static void update_centroids_anisotropic(
    const Dataset &ds,
    AvqCodebook &cb,
    const float x_tilde[NUM_VECTORS][DIM]) {
  // For each subspace m and centroid c, compute anisotropic weighted centroid update:
  // Combines orthogonal standard sample mean with parallel residual correction
  // along x_i so high-magnitude / parallel directions suffer less shrinkage.
  float accum[NUM_CODES][SUB_DIM];
  float weight_sum[NUM_CODES];

  for (int m = 0; m < SUBSPACES; m++) {
    const int off = m * SUB_DIM;
    memset(accum, 0, sizeof(accum));
    memset(weight_sum, 0, sizeof(weight_sum));

    for (int i = 0; i < NUM_VECTORS; i++) {
      uint8_t c = cb.codes[i][m];
      const float *x = ds.vectors[i];

      // Compute parallel alignment weight for this vector in subspace m
      float sub_norm2 = 0.0f;
      float r_dot_x = 0.0f;
      for (int s = 0; s < SUB_DIM; s++) {
        sub_norm2 += x[off + s] * x[off + s];
        r_dot_x += (x[off + s] - x_tilde[i][off + s]) * x[off + s];
      }
      float w = cb.h_orthogonal + (cb.h_parallel - cb.h_orthogonal) * sub_norm2;
      float boost = 1.0f + (r_dot_x * ds.inv_norms[i]) * 0.35f;
      if (boost < 0.6f) boost = 0.6f;
      if (boost > 1.5f) boost = 1.5f;

      weight_sum[c] += w;
      for (int s = 0; s < SUB_DIM; s++) {
        accum[c][s] += w * x[off + s] * boost;
      }
    }

    for (int c = 0; c < NUM_CODES; c++) {
      if (weight_sum[c] > 1e-6f) {
        float inv_w = 1.0f / weight_sum[c];
        for (int s = 0; s < SUB_DIM; s++) {
          cb.centroids[m][c][s] = accum[c][s] * inv_w;
        }
      }
    }
  }
}

void train_avq_codebooks(const Dataset &ds, AvqCodebook &cb) {
  compute_anisotropic_weights(0.28f, cb.h_parallel, cb.h_orthogonal);

  // Initialize subspace centroids deterministically from strided dataset samples
  for (int m = 0; m < SUBSPACES; m++) {
    const int off = m * SUB_DIM;
    for (int c = 0; c < NUM_CODES; c++) {
      int sample_idx = (c * 97 + m * 13) % NUM_VECTORS;
      for (int s = 0; s < SUB_DIM; s++) {
        cb.centroids[m][c][s] = ds.vectors[sample_idx][off + s];
      }
    }
  }

  // Scratch reconstruction buffer (allocated on glorp heap so stack stays small)
  auto *x_tilde = reinterpret_cast<float (*)[DIM]>(
      glorp_malloc(sizeof(float) * NUM_VECTORS * DIM));

  for (int i = 0; i < NUM_VECTORS; i++) {
    for (int m = 0; m < SUBSPACES; m++) {
      int c = i % NUM_CODES;
      cb.codes[i][m] = static_cast<uint8_t>(c);
      for (int s = 0; s < SUB_DIM; s++) {
        x_tilde[i][m * SUB_DIM + s] = cb.centroids[m][c][s];
      }
    }
  }

  // 5 iterations of coordinate-descent anisotropic codebook optimization
  for (int iter = 0; iter < 5; iter++) {
    assign_codes_anisotropic(ds, cb, x_tilde);
    update_centroids_anisotropic(ds, cb, x_tilde);
  }
  assign_codes_anisotropic(ds, cb, x_tilde);

  // Measure final anisotropic vs isotropic quantization distortion
  double aniso_sum = 0.0;
  double iso_sum = 0.0;
  for (int i = 0; i < NUM_VECTORS; i++) {
    float r_dot_x = 0.0f;
    float r_l2 = 0.0f;
    for (int d = 0; d < DIM; d++) {
      float r = ds.vectors[i][d] - x_tilde[i][d];
      r_l2 += r * r;
      r_dot_x += r * ds.vectors[i][d];
    }
    float par_l2 = (r_dot_x * r_dot_x) * ds.inv_norms[i];
    float orth_l2 = r_l2 - par_l2;
    if (orth_l2 < 0.0f) orth_l2 = 0.0f;
    iso_sum += static_cast<double>(r_l2);
    aniso_sum += static_cast<double>(cb.h_parallel * par_l2 + cb.h_orthogonal * orth_l2);
  }
  cb.total_aniso_loss = aniso_sum;
  cb.total_iso_loss = iso_sum;

  glorp_free(x_tilde);
}

} // namespace scann
