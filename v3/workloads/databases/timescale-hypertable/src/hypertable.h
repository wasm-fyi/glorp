#ifndef HYPERTABLE_H
#define HYPERTABLE_H

#include <stdbool.h>
#include <stdint.h>
#include "glorp_shim.h"

#define CHUNK_DURATION_MS 3600000LL   /* 1 hour per chunk */
#define CAGG_BUCKET_MS    300000LL    /* 5 minutes per continuous agg bucket */
#define NUM_DEVICES       16
#define MAX_CHUNKS        24
#define MAX_ROWS_PER_CHUNK 1024
#define BT_ORDER          16          /* max keys per B+Tree node */

typedef struct {
  int64_t ts;
  uint32_t device_id;
  int32_t value;      /* scaled integer telemetry (e.g. millidegrees / milliwatts) */
} TsSample;

typedef struct BtNode {
  bool is_leaf;
  uint16_t count;
  uint64_t keys[BT_ORDER];          /* composite: ((uint64_t)device_id << 48) | (uint64_t)ts */
  TsSample samples[BT_ORDER];       /* used in leaf nodes */
  struct BtNode *children[BT_ORDER + 1]; /* used in internal nodes */
  struct BtNode *next_leaf;
} BtNode;

typedef struct {
  int32_t chunk_id;
  int64_t t_start;
  int64_t t_end;
  uint32_t row_count;
  bool is_compressed;
  BtNode *root;
  BtNode *first_leaf;
  /* LZ4-compressed columnar payload when sealed */
  uint8_t *lz4_buf;
  int32_t lz4_bytes;
  int32_t raw_bytes;
} TimeChunk;

typedef struct {
  TimeChunk chunks[MAX_CHUNKS];
  int32_t num_chunks;
  uint64_t total_inserts;
  uint32_t compressions;
  uint32_t decompressions;
} Hypertable;

#define MAX_CAGG_BUCKETS 512

typedef struct {
  int64_t bucket_ts;
  uint32_t device_id;
  uint32_t count;
  int64_t sum;
  int32_t min_val;
  int32_t max_val;
  uint64_t sum_sq;
} CaggRow;

typedef struct {
  int64_t start_ts;
  int64_t end_ts;
} DirtyWindow;

typedef struct {
  CaggRow rows[MAX_CAGG_BUCKETS * NUM_DEVICES];
  int32_t num_buckets;
  int64_t base_ts;
  int64_t watermark_ts;
  DirtyWindow dirty[64];
  int32_t num_dirty;
  uint32_t refresh_passes;
  uint64_t rows_scanned_during_refresh;
} ContinuousAgg;

void hypertable_init(Hypertable *ht);
void hypertable_insert(Hypertable *ht, ContinuousAgg *cagg, const TsSample *s);
int32_t hypertable_compress_older_than(Hypertable *ht, int64_t cutoff_ts);
uint32_t chunk_scan_range(
    Hypertable *ht,
    TimeChunk *c,
    int64_t win_start,
    int64_t win_end,
    TsSample *out_buf,
    uint32_t max_out);

void cagg_init(ContinuousAgg *cagg, int64_t base_ts, int32_t num_buckets);
void cagg_mark_dirty(ContinuousAgg *cagg, int64_t ts);
uint32_t cagg_refresh_to_watermark(Hypertable *ht, ContinuousAgg *cagg, int64_t new_watermark);
uint64_t cagg_verify_against_raw(Hypertable *ht, ContinuousAgg *cagg);

#endif /* HYPERTABLE_H */
