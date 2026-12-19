#include "hypertable.h"
#include <string.h>

void cagg_init(ContinuousAgg *cagg, int64_t base_ts, int32_t num_buckets) {
  memset(cagg, 0, sizeof(*cagg));
  cagg->base_ts = base_ts;
  cagg->num_buckets = num_buckets;
  cagg->watermark_ts = base_ts;
  for (int32_t b = 0; b < num_buckets; b++) {
    int64_t bts = base_ts + (int64_t)b * CAGG_BUCKET_MS;
    for (uint32_t d = 0; d < NUM_DEVICES; d++) {
      CaggRow *r = &cagg->rows[b * NUM_DEVICES + (int32_t)d];
      r->bucket_ts = bts;
      r->device_id = d;
      r->min_val = 0x7FFFFFFF;
      r->max_val = -0x7FFFFFFF - 1;
    }
  }
}

void cagg_mark_dirty(ContinuousAgg *cagg, int64_t ts) {
  int64_t b_start = ((ts - cagg->base_ts) / CAGG_BUCKET_MS) * CAGG_BUCKET_MS + cagg->base_ts;
  int64_t b_end = b_start + CAGG_BUCKET_MS;
  for (int32_t i = 0; i < cagg->num_dirty; i++) {
    if (cagg->dirty[i].start_ts <= b_end && cagg->dirty[i].end_ts >= b_start) {
      if (b_start < cagg->dirty[i].start_ts) cagg->dirty[i].start_ts = b_start;
      if (b_end > cagg->dirty[i].end_ts) cagg->dirty[i].end_ts = b_end;
      return;
    }
  }
  if (cagg->num_dirty < 64) {
    cagg->dirty[cagg->num_dirty].start_ts = b_start;
    cagg->dirty[cagg->num_dirty].end_ts = b_end;
    cagg->num_dirty++;
  }
}

static void refresh_window(Hypertable *ht, ContinuousAgg *cagg, int64_t w_start, int64_t w_end) {
  int32_t b_lo = (int32_t)((w_start - cagg->base_ts) / CAGG_BUCKET_MS);
  int32_t b_hi = (int32_t)((w_end - 1 - cagg->base_ts) / CAGG_BUCKET_MS);
  if (b_lo < 0) b_lo = 0;
  if (b_hi >= cagg->num_buckets) b_hi = cagg->num_buckets - 1;
  if (b_lo > b_hi) return;

  for (int32_t b = b_lo; b <= b_hi; b++) {
    for (uint32_t d = 0; d < NUM_DEVICES; d++) {
      CaggRow *r = &cagg->rows[b * NUM_DEVICES + (int32_t)d];
      r->count = 0;
      r->sum = 0;
      r->min_val = 0x7FFFFFFF;
      r->max_val = -0x7FFFFFFF - 1;
      r->sum_sq = 0;
    }
  }

  TsSample *scratch = (TsSample *)glorp_malloc(MAX_ROWS_PER_CHUNK * sizeof(TsSample));
  for (int32_t ci = 0; ci < ht->num_chunks; ci++) {
    TimeChunk *c = &ht->chunks[ci];
    uint32_t n = chunk_scan_range(ht, c, w_start, w_end, scratch, MAX_ROWS_PER_CHUNK);
    cagg->rows_scanned_during_refresh += n;
    for (uint32_t k = 0; k < n; k++) {
      int32_t b = (int32_t)((scratch[k].ts - cagg->base_ts) / CAGG_BUCKET_MS);
      if (b < b_lo || b > b_hi) continue;
      CaggRow *r = &cagg->rows[b * NUM_DEVICES + (int32_t)scratch[k].device_id];
      int32_t v = scratch[k].value;
      r->count++;
      r->sum += v;
      if (v < r->min_val) r->min_val = v;
      if (v > r->max_val) r->max_val = v;
      r->sum_sq += (uint64_t)((int64_t)v * (int64_t)v);
    }
  }
  glorp_free(scratch);
}

uint32_t cagg_refresh_to_watermark(Hypertable *ht, ContinuousAgg *cagg, int64_t new_watermark) {
  cagg->refresh_passes++;
  uint32_t windows_refreshed = 0;

  /* 1. Recompute any invalidated dirty windows below existing watermark */
  for (int32_t i = 0; i < cagg->num_dirty; i++) {
    int64_t ws = cagg->dirty[i].start_ts;
    int64_t we = cagg->dirty[i].end_ts;
    if (we > new_watermark) we = new_watermark;
    if (ws < we) {
      refresh_window(ht, cagg, ws, we);
      windows_refreshed++;
    }
  }
  cagg->num_dirty = 0;

  /* 2. Materialize newly closed [old_watermark, new_watermark) window */
  if (new_watermark > cagg->watermark_ts) {
    refresh_window(ht, cagg, cagg->watermark_ts, new_watermark);
    cagg->watermark_ts = new_watermark;
    windows_refreshed++;
  }
  return windows_refreshed;
}

uint64_t cagg_verify_against_raw(Hypertable *ht, ContinuousAgg *cagg) {
  CaggRow *truth = (CaggRow *)glorp_calloc((size_t)(cagg->num_buckets * NUM_DEVICES), sizeof(CaggRow));
  for (int32_t b = 0; b < cagg->num_buckets; b++) {
    for (uint32_t d = 0; d < NUM_DEVICES; d++) {
      CaggRow *t = &truth[b * NUM_DEVICES + (int32_t)d];
      t->bucket_ts = cagg->base_ts + (int64_t)b * CAGG_BUCKET_MS;
      t->device_id = d;
      t->min_val = 0x7FFFFFFF;
      t->max_val = -0x7FFFFFFF - 1;
    }
  }

  TsSample *scratch = (TsSample *)glorp_malloc(MAX_ROWS_PER_CHUNK * sizeof(TsSample));
  for (int32_t ci = 0; ci < ht->num_chunks; ci++) {
    uint32_t n = chunk_scan_range(ht, &ht->chunks[ci], cagg->base_ts, cagg->watermark_ts, scratch, MAX_ROWS_PER_CHUNK);
    for (uint32_t k = 0; k < n; k++) {
      int32_t b = (int32_t)((scratch[k].ts - cagg->base_ts) / CAGG_BUCKET_MS);
      if (b < 0 || b >= cagg->num_buckets) continue;
      CaggRow *t = &truth[b * NUM_DEVICES + (int32_t)scratch[k].device_id];
      int32_t v = scratch[k].value;
      t->count++;
      t->sum += v;
      if (v < t->min_val) t->min_val = v;
      if (v > t->max_val) t->max_val = v;
      t->sum_sq += (uint64_t)((int64_t)v * (int64_t)v);
    }
  }
  glorp_free(scratch);

  uint64_t active_buckets = 0;
  for (int32_t i = 0; i < cagg->num_buckets * NUM_DEVICES; i++) {
    const CaggRow *m = &cagg->rows[i];
    const CaggRow *t = &truth[i];
    if (m->count != t->count || m->sum != t->sum || m->sum_sq != t->sum_sq) {
      __builtin_trap();
    }
    if (m->count > 0 && (m->min_val != t->min_val || m->max_val != t->max_val)) {
      __builtin_trap();
    }
    if (m->count > 0) active_buckets++;
  }
  glorp_free(truth);
  return active_buckets;
}
