#ifndef GLORP_LSM_H
#define GLORP_LSM_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"
#include "lz4.h"
#ifndef XXH_NO_XXH3
#define XXH_NO_XXH3 1
#endif
#include "xxhash.h"

/* ============================================================================
 * Universal / Size-Tiered LSM-Tree Storage Engine in Wasm 3.0 Memory64
 * ============================================================================ */

#define LSM_BLOCK_RAW_CAP     4096u
#define LSM_BLOCK_COMP_CAP    4608u
#define LSM_MAX_VAL_LEN       160u
#define LSM_MEMTABLE_FLUSH_BYTES (44u * 1024u)
#define LSM_MAX_RUNS          24u
#define LSM_MAX_FENCES_RUN    1024u
#define LSM_CACHE_SLOTS       64u
#define LSM_SKIP_MAX_LEVEL    14u
#define LSM_BLOOM_WORDS_PER_BLK 8u /* 256-bit SIMD cache-line bloom block */

/* Entry value type */
#define LSM_KIND_PUT          1u
#define LSM_KIND_TOMBSTONE    2u

/* Write-Ahead Log record header (24 bytes) */
typedef struct {
    uint64_t key;
    uint64_t seqno;
    uint32_t val_len;
    uint8_t  kind;
    uint8_t  _pad[3];
    uint64_t checksum;
} WalRecordHdr;

/* MemTable SkipList node */
typedef struct SkipNode {
    uint64_t key;
    uint64_t seqno;
    uint32_t val_len;
    uint8_t  kind;
    uint8_t  level;
    uint8_t  *val;
    struct SkipNode *next[LSM_SKIP_MAX_LEVEL];
} SkipNode;

typedef struct {
    SkipNode *head;
    uint32_t max_level;
    uint32_t count;
    size_t   approx_bytes;
    uint64_t rng_state;
    uint64_t wal_hash;
    uint64_t wal_records;
} MemTable;

/* Blocked SIMD Bloom Filter (256-bit blocks, 6 probes per key) */
typedef struct {
    uint32_t *words;     /* 16-byte aligned, num_blocks * 8 uint32_t words */
    uint32_t num_blocks;
    uint32_t num_keys;
} BloomFilter;

/* SSTable Fence Pointer + Fractional Cascading links to the next older run */
typedef struct {
    uint64_t min_key;
    uint64_t max_key;
    uint64_t arena_off;   /* 64-bit byte offset inside memory64 run arena */
    uint32_t comp_len;    /* LZ4 compressed size */
    uint32_t raw_len;     /* Uncompressed block size */
    uint32_t num_entries;
    uint32_t cascade_lo;  /* Lower fence idx in next older run */
    uint32_t cascade_hi;  /* Upper fence idx (inclusive) in next older run */
    uint32_t _pad;
    uint64_t block_xxh64; /* XXH64 checksum of compressed payload */
} FenceEntry;

/* Packed entry header inside a raw 4 KiB SSTable data block (24 bytes, zero hidden padding) */
typedef struct {
    uint64_t key;
    uint64_t seqno;
    uint16_t val_len;
    uint8_t  kind;
    uint8_t  _pad[5];
} BlockEntryHdr;

/* Sorted SSTable Run stored in the Memory64 Arena */
typedef struct {
    uint64_t    run_id;
    uint64_t    min_key;
    uint64_t    max_key;
    uint32_t    num_blocks;
    uint32_t    num_entries;
    uint64_t    raw_bytes;
    uint64_t    comp_bytes;
    uint8_t     tier_level;
    FenceEntry *fences;
    BloomFilter bloom;
} SortedRun;

/* Direct-mapped / 2-way Block Cache entry holding LZ4-decompressed 4 KiB blocks */
typedef struct {
    uint64_t run_id;
    uint32_t block_idx;
    uint32_t raw_len;
    uint32_t num_entries;
    uint32_t valid;
    uint8_t  data[LSM_BLOCK_RAW_CAP];
} CacheSlot;

/* Memory64 Sorted-Run Slab Arena */
typedef struct {
    uint8_t *base;
    uint64_t capacity;
    uint64_t used;
} Mem64Arena;

/* Universal Compaction + Engine Telemetry */
typedef struct {
    uint64_t writes_user;
    uint64_t deletes_user;
    uint64_t flushes;
    uint64_t compactions;
    uint64_t bytes_user_in;
    uint64_t bytes_written_flush;
    uint64_t bytes_written_compact;
    uint64_t bytes_read_compact;
    uint64_t tombstones_gc;
    uint64_t versions_deduped;
    uint64_t bloom_rejects;
    uint64_t bloom_false_pos;
    uint64_t cache_hits;
    uint64_t cache_misses;
    uint64_t cascade_probes;
} LsmStats;

typedef struct {
    Mem64Arena arena;
    MemTable   mem;
    SortedRun *runs[LSM_MAX_RUNS]; /* runs[0] = newest, runs[num_runs-1] = oldest */
    uint32_t   num_runs;
    uint64_t   next_seqno;
    uint64_t   next_run_id;
    uint32_t   max_runs_budget;
    uint32_t   size_ratio_pct;
    CacheSlot  cache[LSM_CACHE_SLOTS];
    LsmStats   stats;
} LsmEngine;

/* Result of a point lookup */
typedef struct {
    bool     found;
    uint64_t seqno;
    uint32_t val_len;
    uint8_t  val[LSM_MAX_VAL_LEN];
} LookupResult;

/* Result of a range scan */
typedef struct {
    uint64_t count;
    uint64_t hash;
} ScanResult;

/* bloom.c */
void bloom_init(BloomFilter *bf, uint32_t expected_keys);
void bloom_add(BloomFilter *bf, uint64_t key);
bool bloom_may_contain(const BloomFilter *bf, uint64_t key);

/* memtable.c */
void memtable_init(MemTable *mt, uint64_t seed);
void memtable_put(MemTable *mt, uint64_t key, uint64_t seqno, uint8_t kind,
                  const uint8_t *val, uint32_t val_len);
bool memtable_get(const MemTable *mt, uint64_t key, LookupResult *out, bool *is_tombstone);

/* sstable.c */
void arena_init(Mem64Arena *a, uint64_t capacity);
uint64_t arena_alloc_append(Mem64Arena *a, const uint8_t *src, uint32_t len);
SortedRun *sstable_flush_memtable(LsmEngine *eng);
const CacheSlot *sstable_load_block(LsmEngine *eng, const SortedRun *run, uint32_t block_idx);
uint32_t sstable_find_fence(const SortedRun *run, uint64_t key, uint32_t lo, uint32_t hi);
bool sstable_search_block(const CacheSlot *blk, uint64_t key, LookupResult *out, bool *is_tombstone);
void lsm_rebuild_cascades(LsmEngine *eng);

/* compaction.c */
void lsm_maybe_compact(LsmEngine *eng);
void lsm_force_compact_range(LsmEngine *eng, uint32_t start, uint32_t end);
bool lsm_get(LsmEngine *eng, uint64_t key, LookupResult *out);
ScanResult lsm_range_scan(LsmEngine *eng, uint64_t lo_key, uint64_t hi_key);

#endif /* GLORP_LSM_H */
