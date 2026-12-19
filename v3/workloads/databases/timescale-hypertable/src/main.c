#include "hypertable.h"
#include "xxhash.h"

uint64_t benchmark(void) {
  glorp_heap_reset();

  Hypertable *ht = (Hypertable *)glorp_malloc(sizeof(Hypertable));
  ContinuousAgg *cagg = (ContinuousAgg *)glorp_malloc(sizeof(ContinuousAgg));
  hypertable_init(ht);

  const int64_t BASE_TS = 1700000000000LL;
  const int32_t TOTAL_HOURS = 14;
  const int32_t TOTAL_BUCKETS = TOTAL_HOURS * 12; /* 12 x 5-min buckets per hour = 168 */
  cagg_init(cagg, BASE_TS, TOTAL_BUCKETS);

  uint64_t rng = 0x71DE5CA1E0012026ULL;

  /* Phase 1: Stream 4,480 telemetry points across 14 hours with periodic compression & CAGG refresh */
  for (int32_t i = 0; i < 4480; i++) {
    uint64_t r = glorp_splitmix64(&rng);
    int64_t hour_off = ((int64_t)i * TOTAL_HOURS * CHUNK_DURATION_MS) / 4480;
    int64_t jitter = (int64_t)((r % 180000ULL)) - 90000LL;
    int64_t ts = BASE_TS + hour_off + jitter;
    if (ts < BASE_TS) ts = BASE_TS;
    if (ts >= BASE_TS + (int64_t)TOTAL_HOURS * CHUNK_DURATION_MS) {
      ts = BASE_TS + (int64_t)TOTAL_HOURS * CHUNK_DURATION_MS - 1;
    }
    TsSample s;
    s.ts = ts;
    s.device_id = (uint32_t)((r >> 20) & (NUM_DEVICES - 1));
    s.value = (int32_t)(1800 + ((r >> 32) % 2400));
    hypertable_insert(ht, cagg, &s);

    if (i == 1600) {
      hypertable_compress_older_than(ht, BASE_TS + 4LL * CHUNK_DURATION_MS);
      cagg_refresh_to_watermark(ht, cagg, BASE_TS + 5LL * CHUNK_DURATION_MS);
    } else if (i == 3200) {
      hypertable_compress_older_than(ht, BASE_TS + 9LL * CHUNK_DURATION_MS);
      cagg_refresh_to_watermark(ht, cagg, BASE_TS + 10LL * CHUNK_DURATION_MS);
    }
  }

  /* Compress chunks older than hour 12 and advance CAGG watermark to hour 12 */
  hypertable_compress_older_than(ht, BASE_TS + 12LL * CHUNK_DURATION_MS);
  cagg_refresh_to_watermark(ht, cagg, BASE_TS + 12LL * CHUNK_DURATION_MS);

  /* Phase 2: Inject 480 late-arriving out-of-order samples into compressed & active chunks */
  for (int32_t i = 0; i < 480; i++) {
    uint64_t r = glorp_splitmix64(&rng);
    int64_t ts = BASE_TS + (int64_t)(r % (uint64_t)(14LL * CHUNK_DURATION_MS));
    TsSample s;
    s.ts = ts;
    s.device_id = (uint32_t)((r >> 24) & (NUM_DEVICES - 1));
    s.value = (int32_t)(2100 + ((r >> 36) % 1900));
    hypertable_insert(ht, cagg, &s);
  }

  /* Re-compress older chunks and incrementally refresh CAGG to end of hour 14 */
  hypertable_compress_older_than(ht, BASE_TS + 12LL * CHUNK_DURATION_MS);
  cagg_refresh_to_watermark(ht, cagg, BASE_TS + (int64_t)TOTAL_HOURS * CHUNK_DURATION_MS);

  /* Phase 3: Exact verification of materialized CAGG against raw scans */
  uint64_t active_buckets = cagg_verify_against_raw(ht, cagg);

  uint64_t h = XXH64(cagg->rows, (size_t)(TOTAL_BUCKETS * NUM_DEVICES) * sizeof(CaggRow), 0x71DE5C01ULL);
  h = glorp_fnv1a64_u64(h, active_buckets);
  h = glorp_fnv1a64_u64(h, ht->total_inserts);
  h = glorp_fnv1a64_u64(h, ((uint64_t)ht->compressions << 32) | ht->decompressions);
  h = glorp_fnv1a64_u64(h, ((uint64_t)cagg->refresh_passes << 32) | (uint64_t)ht->num_chunks);
  h = glorp_fnv1a64_u64(h, cagg->rows_scanned_during_refresh);
  return h;
}
