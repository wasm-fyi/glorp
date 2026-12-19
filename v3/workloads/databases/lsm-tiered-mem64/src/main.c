#include "lsm.h"

/* Compiler-rt 128-bit integer multiply for freestanding wasm64 -nostdlib */
__int128 __multi3(__int128 a, __int128 b) {
    uint64_t a_lo = (uint64_t)a;
    uint64_t a_hi = (uint64_t)((unsigned __int128)a >> 64);
    uint64_t b_lo = (uint64_t)b;
    uint64_t b_hi = (uint64_t)((unsigned __int128)b >> 64);

    uint64_t a0 = a_lo & 0xFFFFFFFFULL, a1 = a_lo >> 32;
    uint64_t b0 = b_lo & 0xFFFFFFFFULL, b1 = b_lo >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + a_lo * b_hi + a_hi * b_lo;
    return (__int128)(((unsigned __int128)hi << 64) | (unsigned __int128)lo);
}

/*
 * Universal / Size-Tiered LSM-Tree Storage Engine Benchmark Driver (Memory64)
 * Links real vendored LZ4 (v1.10.0) and xxHash (v0.8.2) via glorp_shim.
 */

static void lsm_engine_init(LsmEngine *eng) {
    memset(eng, 0, sizeof(*eng));
    arena_init(&eng->arena, 12ULL * 1024ULL * 1024ULL); /* 12 MiB memory64 sorted-run arena */
    memtable_init(&eng->mem, 0x243F6A8885A308D3ULL);
    eng->next_seqno = 1;
    eng->next_run_id = 1;
    eng->max_runs_budget = 5;
    eng->size_ratio_pct = 20;
}

static void lsm_put(LsmEngine *eng, uint64_t key, const uint8_t *val, uint32_t val_len) {
    uint64_t seq = eng->next_seqno++;
    memtable_put(&eng->mem, key, seq, LSM_KIND_PUT, val, val_len);
    eng->stats.writes_user++;
    eng->stats.bytes_user_in += sizeof(uint64_t) + val_len;

    if (eng->mem.approx_bytes >= LSM_MEMTABLE_FLUSH_BYTES) {
        SortedRun *run = sstable_flush_memtable(eng);
        if (run) {
            /* Prepend newest run at index 0 */
            for (uint32_t i = eng->num_runs; i > 0; i--) {
                eng->runs[i] = eng->runs[i - 1u];
            }
            eng->runs[0] = run;
            eng->num_runs++;
            lsm_rebuild_cascades(eng);
            lsm_maybe_compact(eng);
        }
    }
}

static void lsm_delete(LsmEngine *eng, uint64_t key) {
    uint64_t seq = eng->next_seqno++;
    memtable_put(&eng->mem, key, seq, LSM_KIND_TOMBSTONE, NULL, 0);
    eng->stats.deletes_user++;

    if (eng->mem.approx_bytes >= LSM_MEMTABLE_FLUSH_BYTES) {
        SortedRun *run = sstable_flush_memtable(eng);
        if (run) {
            for (uint32_t i = eng->num_runs; i > 0; i--) {
                eng->runs[i] = eng->runs[i - 1u];
            }
            eng->runs[0] = run;
            eng->num_runs++;
            lsm_rebuild_cascades(eng);
            lsm_maybe_compact(eng);
        }
    }
}

/* Synthesize realistic semi-structured compressible telemetry/JSON payloads (48..136 B) */
static uint32_t make_payload(uint8_t *buf, uint64_t key, uint32_t rev, uint64_t rng) {
    static const char kTemplate[] =
        "{\"tenant\":\"us-west-04\",\"service\":\"order-ledger\",\"status\":\"committed\","
        "\"region\":\"eu-central\",\"payload\":\"";
    uint32_t base_len = (uint32_t)(sizeof(kTemplate) - 1u);
    uint32_t extra = 16u + (uint32_t)(rng & 31u);
    uint32_t total = base_len + extra;
    if (total > LSM_MAX_VAL_LEN) total = LSM_MAX_VAL_LEN;

    memcpy(buf, kTemplate, base_len);
    for (uint32_t i = base_len; i < total; i++) {
        uint64_t mix = (key * 31ULL + rev * 131ULL + i * 17ULL) ^ rng;
        buf[i] = (uint8_t)('a' + (mix % 26u));
    }
    /* Stamp exact revision & key tag at bytes 12..20 so updates change payload deterministically */
    buf[12] = (uint8_t)('0' + (rev % 10u));
    buf[13] = (uint8_t)('0' + ((rev / 10u) % 10u));
    buf[14] = (uint8_t)('a' + (key % 26u));
    return total;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    LsmEngine *eng = (LsmEngine *)glorp_malloc(sizeof(LsmEngine));
    lsm_engine_init(eng);

    uint64_t rng = 0x517CC1B727220A95ULL;
    uint8_t val_buf[LSM_MAX_VAL_LEN];
    uint64_t checksum = glorp_fnv1a64_init();

    /* =========================================================================
     * Phase 1: Ingest 5,200 KV records (mixed sequential, hot-zipf, and random)
     *          triggering ~11 MemTable flushes & tiered universal compactions!
     * ========================================================================= */
    for (uint32_t i = 0; i < 5200u; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint64_t key;
        if ((i & 3u) == 0u) {
            /* Sequential time-series keys */
            key = 100000ULL + (uint64_t)i * 7ULL;
        } else if ((i & 3u) == 1u) {
            /* Skewed hot working set (512 hot keys updated repeatedly) */
            key = 500000ULL + ((r % 512u) * 13ULL);
        } else {
            /* Uniform random 32-bit keyspace */
            key = 1000000ULL + (r % 250000ULL);
        }
        uint32_t vlen = make_payload(val_buf, key, i, r);
        lsm_put(eng, key, val_buf, vlen);
    }

    /* =========================================================================
     * Phase 2: Overwrite storm + 700 Tombstone Deletions across tiers
     * ========================================================================= */
    for (uint32_t i = 0; i < 1600u; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint64_t key = ((i & 1u) == 0u)
            ? (100000ULL + (uint64_t)((i * 3u) % 5200u) * 7ULL)
            : (500000ULL + ((r % 512u) * 13ULL));
        uint32_t vlen = make_payload(val_buf, key, 10000u + i, r);
        lsm_put(eng, key, val_buf, vlen);

        if ((i & 1u) == 0u && i < 1400u) {
            uint64_t del_key = 100000ULL + (uint64_t)(i * 2u) * 7ULL;
            lsm_delete(eng, del_key);
        }
    }

    /* Force one final universal compaction of the oldest 2 tiers if >= 4 runs */
    if (eng->num_runs >= 4u) {
        lsm_force_compact_range(eng, eng->num_runs - 2u, eng->num_runs - 1u);
    }

    /* =========================================================================
     * Phase 3: 3,200 Point Lookups (hits, updated keys, deleted tombstones,
     *          and absent keys exercising Blocked SIMD Bloom + Cascading)
     * ========================================================================= */
    LookupResult lr;
    uint64_t hits = 0, misses = 0;
    for (uint32_t q = 0; q < 3200u; q++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint64_t probe_key;
        uint32_t kind = q & 3u;
        if (kind == 0u) {
            /* Existing / deleted sequential key */
            probe_key = 100000ULL + (uint64_t)((q * 5u) % 5200u) * 7ULL;
        } else if (kind == 1u) {
            /* Hot overwritten key */
            probe_key = 500000ULL + ((r % 512u) * 13ULL);
        } else if (kind == 2u) {
            /* Absent key inside range -> tests Bloom filter rejection */
            probe_key = 100001ULL + (r % 240000ULL) * 2ULL;
        } else {
            /* Random key in upper range */
            probe_key = 1000000ULL + (r % 250000ULL);
        }

        if (lsm_get(eng, probe_key, &lr)) {
            hits++;
            checksum = glorp_fnv1a64_u64(checksum, probe_key);
            checksum = glorp_fnv1a64_u64(checksum, lr.seqno);
            checksum = glorp_fnv1a64_u64(checksum, XXH64(lr.val, lr.val_len, lr.seqno));
        } else {
            misses++;
            checksum = glorp_fnv1a64_u64(checksum, probe_key ^ 0x55AA55AAULL);
        }
    }
    checksum = glorp_fnv1a64_u64(checksum, hits);
    checksum = glorp_fnv1a64_u64(checksum, misses);

    /* =========================================================================
     * Phase 4: 80 Multi-Run Merging Range Scans (deduplicating live tiers)
     * ========================================================================= */
    for (uint32_t s = 0; s < 80u; s++) {
        uint64_t lo, hi;
        if (s < 32u) {
            lo = 100000ULL + (uint64_t)s * 1000ULL;
            hi = lo + 1200ULL;
        } else if (s < 56u) {
            lo = 500000ULL + (uint64_t)(s - 32u) * 250ULL;
            hi = lo + 320ULL;
        } else {
            lo = 1000000ULL + (uint64_t)(s - 56u) * 9000ULL;
            hi = lo + 8000ULL;
        }
        ScanResult sr = lsm_range_scan(eng, lo, hi);
        checksum = glorp_fnv1a64_u64(checksum, sr.count);
        checksum = glorp_fnv1a64_u64(checksum, sr.hash);
    }

    /* =========================================================================
     * Phase 5: Fold LSM Engine Metrics (Flushes, Compactions, WA, Bloom, Cache)
     * ========================================================================= */
    checksum = glorp_fnv1a64_u64(checksum, eng->num_runs);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.flushes);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.compactions);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.bytes_written_flush);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.bytes_written_compact);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.tombstones_gc);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.versions_deduped);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.bloom_rejects);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.cache_hits);
    checksum = glorp_fnv1a64_u64(checksum, eng->stats.cascade_probes);

    return checksum;
}
