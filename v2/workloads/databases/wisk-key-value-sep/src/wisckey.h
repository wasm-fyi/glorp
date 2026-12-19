#ifndef WISCKEY_H
#define WISCKEY_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

#define WISC_KEY_BYTES 16
#define VLOG_CAP       (262144u) /* 256 KiB circular vLog forces frequent wrap + GC */
#define VLOG_REC_MAGIC 0x564C4F47u /* 'VLOG' */
#define VLOG_PAD_MAGIC 0x50414421u /* 'PAD!' */

#define MEMTABLE_CAP   96
#define L0_MAX_RUNS    4
#define L1_MAX_RUNS    4
#define MAX_RUN_ENTRIES 1024
#define BLOOM_WORDS    16 /* 1024-bit Bloom filter per SSTable run */

typedef struct {
    uint8_t bytes[WISC_KEY_BYTES];
} WiscKey;

typedef struct {
    WiscKey  key;
    uint64_t vaddr;    /* Monotonic virtual offset in circular vLog */
    uint64_t seq;
    uint32_t val_len;
    uint8_t  tombstone;
    uint8_t  pad[3];
} LsmEntry;

typedef struct {
    uint32_t magic;
    uint32_t val_len;
    uint64_t seq;
    uint64_t checksum;
    WiscKey  key;
} VLogHeader;

typedef struct {
    LsmEntry *entries;
    uint32_t  count;
    WiscKey   min_key;
    WiscKey   max_key;
    uint64_t  bloom[BLOOM_WORDS];
} SstRun;

typedef struct {
    uint8_t *buf;
    uint64_t head_vaddr;
    uint64_t tail_vaddr;
    uint64_t bytes_written;
    uint64_t bytes_reclaimed;
    uint64_t records_gc_live;
    uint64_t records_gc_dead;
} VLog;

typedef struct {
    LsmEntry mem[MEMTABLE_CAP];
    uint32_t mem_count;

    SstRun   l0[L0_MAX_RUNS];
    uint32_t l0_count;

    SstRun   l1[L1_MAX_RUNS];
    uint32_t l1_count;

    SstRun   l2; /* Bottommost merged run */

    uint64_t next_seq;
    uint64_t compactions;
    VLog     vlog;
} WiscDb;

/* SIMD128 16-byte key comparison */
static inline int wisc_key_cmp(const WiscKey *a, const WiscKey *b) {
    v128_t va = wasm_v128_load(a->bytes);
    v128_t vb = wasm_v128_load(b->bytes);
    uint32_t eq_mask = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(va, vb));
    if (eq_mask == 0xFFFFu) return 0;
    uint32_t diff_pos = (uint32_t)__builtin_ctz(~eq_mask);
    return (int)a->bytes[diff_pos] - (int)b->bytes[diff_pos];
}

static inline uint64_t wisc_key_hash(const WiscKey *k) {
    return XXH64(k->bytes, WISC_KEY_BYTES, 0x9E3779B97F4A7C15ULL);
}

/* vLog operations */
void vlog_init(VLog *vl);
uint64_t vlog_used(const VLog *vl);
uint64_t vlog_append(VLog *vl, const WiscKey *key, const uint8_t *val, uint32_t val_len, uint64_t seq, WiscDb *db_for_gc);
bool vlog_read(const VLog *vl, uint64_t vaddr, const WiscKey *expected_key, uint32_t val_len, uint8_t *out_val);
uint32_t vlog_gc_step(WiscDb *db, uint32_t max_scan_bytes);

/* LSM operations */
void wisc_db_init(WiscDb *db);
void wisc_db_put(WiscDb *db, const WiscKey *key, const uint8_t *val, uint32_t val_len);
void wisc_db_del(WiscDb *db, const WiscKey *key);
bool wisc_db_get_meta(const WiscDb *db, const WiscKey *key, LsmEntry *out);
bool wisc_db_get(const WiscDb *db, const WiscKey *key, uint8_t *out_val, uint32_t *out_len);
uint64_t wisc_db_range_checksum(const WiscDb *db, const WiscKey *lo, const WiscKey *hi);

#endif /* WISCKEY_H */
