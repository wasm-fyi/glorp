#include "mvcc.h"
#include "glorp_shim.h"

#define NUM_ACCOUNTS 64u
#define INITIAL_BAL  10000LL

static uint64_t run_mvcc_workload(void) {
    MvccEngine *eng = mvcc_create();
    if (!eng) return 0xDEAD000100000001ULL;

    uint64_t hash = glorp_fnv1a64_init();
    uint64_t rng = 0x51A95407C0FFEE26ULL;

    /* 1. Seed initial account balances */
    int32_t seed_tx = mvcc_begin_tx(eng);
    if (seed_tx < 0) return 0xDEAD000100000002ULL;
    for (uint32_t k = 0; k < NUM_ACCOUNTS; k++) {
        if (!mvcc_write(eng, seed_tx, k, INITIAL_BAL)) return 0xDEAD000100000003ULL;
    }
    if (!mvcc_commit_tx(eng, seed_tx)) return 0xDEAD000100000004ULL;

    const int64_t expected_total = (int64_t)NUM_ACCOUNTS * INITIAL_BAL;

    /* 2. Execute 320 interleaved transactions with concurrent reader snapshots,
          write-write conflict detection, rollbacks, and version-chain GC. */
    int32_t long_reader = -1;
    int64_t long_reader_sum = 0;

    for (uint32_t step = 0; step < 320u; step++) {
        /* Open a long-running analytical snapshot every 25 steps */
        if ((step % 25u) == 0u && long_reader < 0) {
            long_reader = mvcc_begin_tx(eng);
            if (long_reader >= 0) {
                long_reader_sum = 0;
                for (uint32_t k = 0; k < NUM_ACCOUNTS; k++) {
                    int64_t v = 0;
                    if (!mvcc_read(eng, long_reader, k, &v)) return 0xDEAD000200000001ULL;
                    long_reader_sum += v;
                }
                if (long_reader_sum != expected_total) return 0xDEAD000200000002ULL;
            }
        }

        /* Start two concurrent writer transactions to exercise conflicts & visibility */
        int32_t tx_a = mvcc_begin_tx(eng);
        int32_t tx_b = mvcc_begin_tx(eng);
        if (tx_a < 0 || tx_b < 0) return 0xDEAD000300000001ULL;

        uint32_t src_a = (uint32_t)(glorp_splitmix64(&rng) % NUM_ACCOUNTS);
        uint32_t dst_a = (src_a + 1u + (uint32_t)(glorp_splitmix64(&rng) % (NUM_ACCOUNTS - 1u))) % NUM_ACCOUNTS;
        int64_t amt_a = 10 + (int64_t)(glorp_splitmix64(&rng) % 250u);

        int64_t b_src_a = 0, b_dst_a = 0;
        if (!mvcc_read(eng, tx_a, src_a, &b_src_a) || !mvcc_read(eng, tx_a, dst_a, &b_dst_a)) {
            return 0xDEAD000300000002ULL;
        }
        if (!mvcc_write(eng, tx_a, src_a, b_src_a - amt_a) ||
            !mvcc_write(eng, tx_a, dst_a, b_dst_a + amt_a)) {
            mvcc_abort_tx(eng, tx_a);
        } else if ((step % 11u) == 3u) {
            /* Deliberate user rollback to test undo chain restoration */
            mvcc_abort_tx(eng, tx_a);
        } else {
            mvcc_commit_tx(eng, tx_a);
        }

        /* tx_b operates with its earlier snapshot: sometimes hits src_a/dst_a -> conflict! */
        uint32_t src_b = ((step % 5u) == 0u) ? src_a : (uint32_t)(glorp_splitmix64(&rng) % NUM_ACCOUNTS);
        uint32_t dst_b = (src_b + 3u) % NUM_ACCOUNTS;
        int64_t amt_b = 5 + (int64_t)(glorp_splitmix64(&rng) % 100u);

        int64_t b_src_b = 0, b_dst_b = 0;
        if (mvcc_read(eng, tx_b, src_b, &b_src_b) && mvcc_read(eng, tx_b, dst_b, &b_dst_b)) {
            if (!mvcc_write(eng, tx_b, src_b, b_src_b - amt_b) ||
                !mvcc_write(eng, tx_b, dst_b, b_dst_b + amt_b)) {
                mvcc_abort_tx(eng, tx_b);
            } else {
                mvcc_commit_tx(eng, tx_b);
            }
        } else {
            mvcc_abort_tx(eng, tx_b);
        }

        /* Close long-running reader after 12 steps and re-verify repeatable read snapshot */
        if (long_reader >= 0 && (step % 25u) == 12u) {
            int64_t re_sum = 0;
            for (uint32_t k = 0; k < NUM_ACCOUNTS; k++) {
                int64_t v = 0;
                if (!mvcc_read(eng, long_reader, k, &v)) return 0xDEAD000400000001ULL;
                re_sum += v;
                hash = glorp_fnv1a64_u64(hash, (uint64_t)v);
            }
            if (re_sum != long_reader_sum) return 0xDEAD000400000002ULL;
            mvcc_commit_tx(eng, long_reader);
            long_reader = -1;
        }

        /* Exercise auxiliary scratch keys (64..127) with inserts, updates, and tombstone deletes */
        if ((step % 4u) == 0u) {
            int32_t aux = mvcc_begin_tx(eng);
            if (aux >= 0) {
                uint32_t ak = 64u + (step % 64u);
                mvcc_write(eng, aux, ak, (int64_t)(step * 17u + 3u));
                if ((step % 12u) == 0u) {
                    mvcc_delete(eng, aux, 64u + ((step + 5u) % 64u));
                }
                mvcc_commit_tx(eng, aux);
            }
        }

        if ((step % 16u) == 15u) {
            uint32_t gc = mvcc_gc_collect(eng);
            hash = glorp_fnv1a64_u64(hash, (uint64_t)gc);
        }
    }

    if (long_reader >= 0) {
        mvcc_commit_tx(eng, long_reader);
        long_reader = -1;
    }

    /* Final GC and full snapshot verification */
    uint32_t final_gc = mvcc_gc_collect(eng);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)final_gc);

    int32_t vtx = mvcc_begin_tx(eng);
    if (vtx < 0) return 0xDEAD000500000001ULL;
    int64_t final_sum = 0;
    for (uint32_t k = 0; k < NUM_ACCOUNTS; k++) {
        int64_t val = 0;
        if (!mvcc_read(eng, vtx, k, &val)) return 0xDEAD000500000002ULL;
        final_sum += val;
        hash = glorp_fnv1a64_u64(hash, (uint64_t)val);
    }
    if (final_sum != expected_total) return 0xDEAD000500000003ULL;

    for (uint32_t k = 64u; k < 128u; k++) {
        int64_t val = 0;
        if (mvcc_read(eng, vtx, k, &val)) {
            hash = glorp_fnv1a64_u64(hash, (uint64_t)val ^ k);
        }
    }
    mvcc_commit_tx(eng, vtx);

    hash = glorp_fnv1a64_u64(hash, eng->stats.tx_started);
    hash = glorp_fnv1a64_u64(hash, eng->stats.tx_committed);
    hash = glorp_fnv1a64_u64(hash, eng->stats.tx_aborted);
    hash = glorp_fnv1a64_u64(hash, eng->stats.write_conflicts);
    hash = glorp_fnv1a64_u64(hash, eng->stats.versions_reclaimed);
    hash = glorp_fnv1a64_u64(hash, eng->stats.aborted_reclaimed);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)eng->live_versions);

    mvcc_destroy(eng);
    return hash;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_mvcc_workload();
}
