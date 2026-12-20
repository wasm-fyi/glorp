module main;

import delta_types;
import json_log;
import snapshot;
import occ;

extern (C) @nogc nothrow ulong benchmark() {
    glorp_heap_reset();

    enum size_t NUM_COMMITS = 16;
    CommitFile[NUM_COMMITS] commits;
    buildDeltaCommitLog(commits.ptr, NUM_COMMITS);

    // 1. Full JSON replay of versions 0..15
    DeltaSnapshot fullSnap;
    initSnapshot(fullSnap, 64);
    if (replayCommitsRange(fullSnap, commits.ptr, 0, NUM_COMMITS - 1) != 0) {
        return 0xDEAD0001UL;
    }

    // 2. Replay 0..10, write LZ4-compressed Parquet checkpoint, reload, and replay 11..15
    DeltaSnapshot ckBase;
    initSnapshot(ckBase, 64);
    if (replayCommitsRange(ckBase, commits.ptr, 0, 10) != 0) {
        return 0xDEAD0002UL;
    }
    CheckpointBlob ckBlob = writeCheckpoint(&ckBase);
    freeSnapshot(ckBase);

    DeltaSnapshot ckSnap;
    if (loadCheckpoint(&ckBlob, ckSnap) != 0) {
        return 0xDEAD0003UL;
    }
    if (replayCommitsRange(ckSnap, commits.ptr, 11, NUM_COMMITS - 1) != 0) {
        return 0xDEAD0004UL;
    }

    ulong hFull = hashSnapshot(&fullSnap);
    ulong hCk = hashSnapshot(&ckSnap);
    if (hFull != hCk) {
        return 0xDEAD0005UL;
    }

    // 3. Partition pruning + Z-order min/max file skipping across 4 analytical queries
    static immutable char[8] REG_EU = "eu-west";
    static immutable char[8] REG_US = "us-east";
    static immutable char[11] DT_10 = "2026-12-10";
    static immutable char[11] DT_02 = "2026-12-02";

    ScanFilter[4] filters = [
        ScanFilter(REG_EU.ptr, DT_10.ptr, 1764600000L, 1765500000L, 20000L, 90000L),
        ScanFilter(REG_US.ptr, DT_02.ptr, 1764500000L, 1764700000L, 0L, 50000L),
        ScanFilter(null, DT_10.ptr, 1764650000L, 1765100000L, 40000L, 120000L),
        ScanFilter(REG_EU.ptr, null, 1800000000L, 1800100000L, 0L, 100000L), // empty stats prune!
    ];

    ulong h = 14695981039346656037UL;
    h = fnvMix(h, hFull);
    h = fnvMix(h, ckBlob.len);
    h = fnvMix(h, size_t.sizeof); // 8 on Wasm 3.0 memory64!

    for (size_t q = 0; q < 4; q++) {
        PruneStats ps = pruneFilesForQuery(&ckSnap, &filters[q]);
        if (q == 0 && ps.part_pruned == 0) return 0xDEAD0006UL;
        if (q == 3 && (ps.stats_pruned == 0 || ps.selected != 0)) return 0xDEAD0007UL;
        h = fnvMix(h, ps.total_alive);
        h = fnvMix(h, ps.part_pruned);
        h = fnvMix(h, ps.stats_pruned);
        h = fnvMix(h, ps.selected);
        h = fnvMix(h, ps.selected_bytes);
        h = fnvMix(h, cast(ulong)ps.selected_records);
        h = fnvMix(h, ps.digest);
    }

    // 4. Optimistic Concurrency Control (OCC) conflict detection tests
    static immutable char[18] APP_A = "stream-ingestor-A";
    static immutable char[8] REG_AP = "ap-sout";
    TxProposal[4] props = [
        // Safe blind append from v=10 -> rebases cleanly
        TxProposal(10, null, false, APP_A.ptr, 999L, REG_AP.ptr),
        // Reader scanned "us-east" at v=1 -> commit v=3 removed a "us-east" file -> DELETE_READ conflict!
        TxProposal(1, REG_US.ptr, false, null, 0L, REG_AP.ptr),
        // Stale streaming txn idempotency check (version 100 <= recorded 140)
        TxProposal(15, null, false, APP_A.ptr, 100L, REG_AP.ptr),
        // Clean read at head v=15 -> CLEAN commit
        TxProposal(15, REG_EU.ptr, false, null, 0L, REG_EU.ptr),
    ];

    OccOutcome[4] expectedOcc = [
        OccOutcome.OCC_COMMIT_REBASED,
        OccOutcome.OCC_CONFLICT_DELETE_RD,
        OccOutcome.OCC_CONFLICT_STALE_TXN,
        OccOutcome.OCC_COMMIT_CLEAN,
    ];

    for (size_t i = 0; i < 4; i++) {
        OccOutcome got = checkOptimisticConflict(&ckSnap, commits.ptr, NUM_COMMITS - 1, &props[i]);
        if (got != expectedOcc[i]) {
            return 0xDEAD000800000000UL | (i << 8) | cast(ulong)got;
        }
        h = fnvMix(h, cast(ulong)got);
    }

    for (size_t v = 0; v < NUM_COMMITS; v++) {
        h = fnvMix(h, commits[v].xxh64);
    }

    freeSnapshot(fullSnap);
    freeSnapshot(ckSnap);
    return h;
}
