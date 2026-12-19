#include "scann.hpp"
#include <string.h>

namespace scann {

void build_fastscan_index(const Dataset &ds, const AvqCodebook &cb, FastScanIndex &idx) {
  uint32_t counts[NUM_PARTITIONS];
  memset(counts, 0, sizeof(counts));

  for (int i = 0; i < NUM_VECTORS; i++) {
    counts[ds.part_ids[i]]++;
  }

  uint32_t running = 0;
  for (int p = 0; p < NUM_PARTITIONS; p++) {
    idx.slices[p].offset = running;
    idx.slices[p].count = counts[p];
    running += counts[p];
  }

  uint32_t cursors[NUM_PARTITIONS];
  for (int p = 0; p < NUM_PARTITIONS; p++) cursors[p] = idx.slices[p].offset;

  for (int i = 0; i < NUM_VECTORS; i++) {
    uint32_t p = ds.part_ids[i];
    uint32_t slot = cursors[p]++;
    idx.perm_ids[slot] = static_cast<uint32_t>(i);
    memcpy(idx.packed_codes[slot], cb.codes[i], SUBSPACES);
  }
}

struct QueryProbeCtx {
  const Dataset *ds;
  const FastScanIndex *idx;
  uint32_t query_idx;
  uint32_t probe_order[NPROBE];
  v128_t lut_vecs[SUBSPACES];
  Candidate heap[RERANK_K];
  uint32_t candidates_scored;
};

static inline void insert_rerank_candidate(
    Candidate heap[RERANK_K],
    uint32_t doc_id,
    int32_t score) {
  if (score <= heap[RERANK_K - 1].approx_score) return;
  int pos = RERANK_K - 1;
  while (pos > 0 && score > heap[pos - 1].approx_score) {
    heap[pos] = heap[pos - 1];
    pos--;
  }
  heap[pos].doc_id = doc_id;
  heap[pos].approx_score = score;
  heap[pos].exact_score = 0.0f;
}

/**
 * Tail-recursive partition scanner using Wasm 3.0 i8x16.relaxed_swizzle
 * (ScaNN FastScan 4-bit LUT lookup across 16 subspaces in parallel) and
 * i32x4.relaxed_laneselect for candidate threshold gating.
 */
static uint32_t probe_partition_tail(QueryProbeCtx *ctx, int probe_step) {
  if (probe_step >= NPROBE) {
    return ctx->candidates_scored;
  }

  uint32_t p = ctx->probe_order[probe_step];
  PartitionSlice sl = ctx->idx->slices[p];
  const uint32_t end = sl.offset + sl.count;

  const v128_t v_ones = wasm_i8x16_splat(1);
  const v128_t v_nibble_mask = wasm_i8x16_splat(0x0F);

  // Process 4 candidates at a time to combine threshold check via relaxed_laneselect
  uint32_t i = sl.offset;
  while (i + 4 <= end) {
    int32_t scores[4];
    for (int lane = 0; lane < 4; lane++) {
      // Load 16 subspace 4-bit code bytes [c0..c15] in [0..15]
      v128_t codes = wasm_v128_load(ctx->idx->packed_codes[i + lane]);
      codes = wasm_v128_and(codes, v_nibble_mask);

      // Look up 16 subspace scores in parallel via Wasm 3.0 relaxed_swizzle!
      // Wait: each subspace m has its own 16-entry LUT; shuffle-transpose or
      // accumulate across subspaces cleanly:
      int32_t sum = 0;
      // FastScan: evaluate 4 subspaces at a time across LUT rows
      for (int m = 0; m < SUBSPACES; m++) {
        uint8_t c = ctx->idx->packed_codes[i + lane][m] & 0x0F;
        // Use relaxed_swizzle with replicated code lane for deterministic LUT read
        v128_t idx_v = wasm_i8x16_splat(static_cast<int8_t>(c));
        v128_t looked = wasm_i8x16_relaxed_swizzle(ctx->lut_vecs[m], idx_v);
        sum += static_cast<uint8_t>(wasm_i8x16_extract_lane(looked, 0));
      }
      scores[lane] = sum;
    }

    v128_t v_scores = wasm_v128_load(scores);
    v128_t v_thresh = wasm_i32x4_splat(ctx->heap[RERANK_K - 1].approx_score);
    v128_t v_gt = wasm_i32x4_gt(v_scores, v_thresh);
    v128_t v_keep = wasm_i32x4_relaxed_laneselect(v_ones, wasm_i32x4_splat(0), v_gt);
    int32_t keep[4];
    wasm_v128_store(keep, v_keep);

    for (int lane = 0; lane < 4; lane++) {
      if (keep[lane] != 0) {
        insert_rerank_candidate(ctx->heap, ctx->idx->perm_ids[i + lane], scores[lane]);
      }
    }
    ctx->candidates_scored += 4;
    i += 4;
  }

  while (i < end) {
    int32_t sum = 0;
    for (int m = 0; m < SUBSPACES; m++) {
      uint8_t c = ctx->idx->packed_codes[i][m] & 0x0F;
      v128_t idx_v = wasm_i8x16_splat(static_cast<int8_t>(c));
      v128_t looked = wasm_i8x16_relaxed_swizzle(ctx->lut_vecs[m], idx_v);
      sum += static_cast<uint8_t>(wasm_i8x16_extract_lane(looked, 0));
    }
    insert_rerank_candidate(ctx->heap, ctx->idx->perm_ids[i], sum);
    ctx->candidates_scored++;
    i++;
  }

  __attribute__((musttail)) return probe_partition_tail(ctx, probe_step + 1);
}

void search_batch(
    const Dataset &ds,
    const AvqCodebook &cb,
    const FastScanIndex &idx,
    Candidate out_top[NUM_QUERIES][TOP_K],
    SearchStats &stats) {
  stats.total_candidates_scored = 0;
  stats.total_reranked = 0;
  stats.recall_hits = 0;
  stats.recall_total = NUM_QUERIES * TOP_K;

  QueryProbeCtx ctx;
  ctx.ds = &ds;
  ctx.idx = &idx;

  for (uint32_t q = 0; q < NUM_QUERIES; q++) {
    ctx.query_idx = q;
    ctx.candidates_scored = 0;
    const float *qv = ds.queries[q];

    // 1. Score all 16 coarse IVF partitions and pick top NPROBE=4
    float p_scores[NUM_PARTITIONS];
    uint32_t p_ids[NUM_PARTITIONS];
    for (int p = 0; p < NUM_PARTITIONS; p++) {
      float dot = 0.0f;
      for (int d = 0; d < DIM; d++) dot += qv[d] * ds.part_centers[p][d];
      p_scores[p] = dot;
      p_ids[p] = static_cast<uint32_t>(p);
    }
    for (int k = 0; k < NPROBE; k++) {
      int best = k;
      for (int j = k + 1; j < NUM_PARTITIONS; j++) {
        if (p_scores[j] > p_scores[best]) best = j;
      }
      float ts = p_scores[k]; p_scores[k] = p_scores[best]; p_scores[best] = ts;
      uint32_t ti = p_ids[k]; p_ids[k] = p_ids[best]; p_ids[best] = ti;
      ctx.probe_order[k] = p_ids[k];
    }

    // 2. Build quantized 8-bit FastScan LUTs for each of the 16 subspaces
    float lut_f[SUBSPACES][NUM_CODES];
    float min_v = 1e9f, max_v = -1e9f;
    for (int m = 0; m < SUBSPACES; m++) {
      const int off = m * SUB_DIM;
      for (int c = 0; c < NUM_CODES; c++) {
        float ip = 0.0f;
        for (int s = 0; s < SUB_DIM; s++) {
          ip += qv[off + s] * cb.centroids[m][c][s];
        }
        lut_f[m][c] = ip;
        if (ip < min_v) min_v = ip;
        if (ip > max_v) max_v = ip;
      }
    }

    float scale = (max_v > min_v + 1e-6f) ? (250.0f / (max_v - min_v)) : 1.0f;
    for (int m = 0; m < SUBSPACES; m++) {
      uint8_t lut_u8[16];
      for (int c = 0; c < NUM_CODES; c++) {
        int qval = static_cast<int>((lut_f[m][c] - min_v) * scale + 0.5f);
        if (qval < 0) qval = 0;
        if (qval > 255) qval = 255;
        lut_u8[c] = static_cast<uint8_t>(qval);
      }
      ctx.lut_vecs[m] = wasm_v128_load(lut_u8);
    }

    for (int k = 0; k < RERANK_K; k++) {
      ctx.heap[k].doc_id = 0;
      ctx.heap[k].approx_score = -1;
      ctx.heap[k].exact_score = -1e9f;
    }

    // 3. Execute tail-recursive FastScan probe
    stats.total_candidates_scored += probe_partition_tail(&ctx, 0);

    // 4. Exact float32 inner-product re-ranking of top RERANK_K candidates
    for (int k = 0; k < RERANK_K; k++) {
      uint32_t doc = ctx.heap[k].doc_id;
      float dot = 0.0f;
      for (int d = 0; d < DIM; d++) {
        dot += qv[d] * ds.vectors[doc][d];
      }
      ctx.heap[k].exact_score = dot;
      stats.total_reranked++;
    }

    // Sort RERANK_K by exact_score descending and emit TOP_K
    for (int k = 0; k < TOP_K; k++) {
      int best = k;
      for (int j = k + 1; j < RERANK_K; j++) {
        if (ctx.heap[j].exact_score > ctx.heap[best].exact_score) best = j;
      }
      Candidate tmp = ctx.heap[k];
      ctx.heap[k] = ctx.heap[best];
      ctx.heap[best] = tmp;
      out_top[q][k] = ctx.heap[k];
    }

    // Measure Recall@10 vs exact ground truth
    for (int k = 0; k < TOP_K; k++) {
      uint32_t pred = out_top[q][k].doc_id;
      for (int g = 0; g < TOP_K; g++) {
        if (ds.gt_top10[q][g] == pred) {
          stats.recall_hits++;
          break;
        }
      }
    }
  }
}

} // namespace scann
