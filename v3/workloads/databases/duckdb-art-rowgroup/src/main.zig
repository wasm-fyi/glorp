//! glorp v3: duckdb-art-rowgroup
//! Transactional columnar HTAP engine combining DuckDB-style compressed RowGroups,
//! an Adaptive Radix Tree (ART) primary-key uniqueness index, and isolated WAL +
//! Undo buffers with full CRC32 crash-recovery replay verification.

const std = @import("std");
const XxHash64 = std.hash.XxHash64;
const art_mod = @import("art.zig");
const rg_mod = @import("rowgroup.zig");
const wal_mod = @import("wal.zig");

const ArtIndex = art_mod.ArtIndex;
const ColumnarTable = rg_mod.ColumnarTable;
const Row = rg_mod.Row;
const TxManager = wal_mod.TxManager;

// Static memory64 slabs (zero host imports, reset cleanly per benchmark call)
var g_table: ColumnarTable = undefined;
var g_art: ArtIndex = undefined;
var g_tx: TxManager = undefined;

var g_shadow_table: ColumnarTable = undefined;
var g_shadow_art: ArtIndex = undefined;
var g_committed_bits: [256]u8 = undefined;

var g_known_pks: [6144]u64 = undefined;
var g_scan_keys: [1024]u64 = undefined;
var g_scan_rows: [1024]u32 = undefined;
var g_qres: rg_mod.QueryResult = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn makeSyntheticRow(pk: u64, rg_band: u32, rng: *u64) Row {
    const r1 = splitmix64(rng);
    const r2 = splitmix64(rng);
    // Partition cust_id bands across RowGroups so Zone Maps genuinely prune non-overlapping queries
    const cust_base: i32 = @intCast(rg_band * 2000);
    const cust_off: i32 = @intCast(r1 % 1900);
    // Cluster category runs to exercise Dictionary + RLE compression
    const cat: u16 = @intCast(((r1 >> 20) & 3) * 4 + (rg_band & 3));
    const amt: i64 = @as(i64, @intCast((r2 % 50000) + 100)) + @as(i64, rg_band) * 15000;
    const reg: u8 = @intCast((r2 >> 32) & 7);
    return .{
        .pk = pk,
        .cust_id = cust_base + cust_off,
        .category = cat,
        .amount = amt,
        .region = reg,
    };
}

export fn benchmark() u64 {
    g_table.reset();
    g_art.reset();
    g_tx.reset(&g_table, &g_art);

    var rng: u64 = 0xD0C4_DB30_A871_2026;
    var hasher = XxHash64.init(0x20260303);

    // ------------------------------------------------------------------------
    // Phase 1: Bulk load 4,096 rows across 4 RowGroups in 32 batched transactions
    // ------------------------------------------------------------------------
    var known_len: usize = 0;
    for (0..32) |batch| {
        _ = g_tx.begin() catch unreachable;
        const rg_band: u32 = @intCast(batch / 8); // 0..3 matching 4 RowGroups
        for (0..128) |j| {
            // Mix clustered prefixes + dense low bytes so ART exercises Node4/16/48/256
            const prefix: u64 = @as(u64, @intCast((batch % 4) + 1)) << 40;
            const mid: u64 = @as(u64, @intCast((batch * 13 + (j & 31)) & 0xFF)) << 16;
            const low: u64 = (splitmix64(&rng) & 0xFFFF) | (@as(u64, @intCast(j)) << 8);
            var pk = prefix | mid | low;
            while (g_art.lookup(pk) != null) {
                pk +%= 1;
            }
            const row = makeSyntheticRow(pk, rg_band, &rng);
            _ = g_tx.insertRow(row) catch unreachable;
            g_known_pks[known_len] = pk;
            known_len += 1;
        }
        g_tx.commit() catch unreachable;
    }

    // Phase 2: Compress all 4 initial RowGroups and verify lossless decompression
    var total_comp_bytes: u64 = 0;
    for (0..g_table.num_rowgroups) |i| {
        total_comp_bytes += g_table.rowgroups[i].compress();
        const dec_h = g_table.rowgroups[i].verifyDecompression();
        hasher.update(std.mem.asBytes(&dec_h));
    }
    hasher.update(std.mem.asBytes(&total_comp_bytes));

    // ------------------------------------------------------------------------
    // Phase 3: 180 Mixed OLTP Transactions (inserts, PK-conflict rollbacks,
    // updates, explicit aborts, and ART-shrinking deletes)
    // ------------------------------------------------------------------------
    for (0..180) |tx_i| {
        const mode = tx_i % 5;
        _ = g_tx.begin() catch unreachable;

        if (mode == 0) {
            // Multi-row insert committing cleanly into RowGroup 4+
            var ok = true;
            for (0..4) |k| {
                const pk = (@as(u64, 5) << 40) | (@as(u64, @intCast(tx_i * 17 + k)) << 12) | (splitmix64(&rng) & 0xFFF);
                const row = makeSyntheticRow(pk, 4, &rng);
                if (g_tx.insertRow(row)) |_| {
                    if (known_len < g_known_pks.len) {
                        g_known_pks[known_len] = pk;
                        known_len += 1;
                    }
                } else |_| {
                    ok = false;
                    break;
                }
            }
            if (ok) {
                g_tx.commit() catch unreachable;
            } else {
                g_tx.abort() catch unreachable;
            }
        } else if (mode == 1) {
            // Intentional mid-transaction ART primary-key uniqueness conflict -> full Undo rollback!
            const temp_pk = (@as(u64, 9) << 40) | @as(u64, @intCast(tx_i * 101 + 7));
            _ = g_tx.insertRow(makeSyntheticRow(temp_pk, 5, &rng)) catch unreachable;
            // Collide on an existing live key from Phase 1
            const dup_pk = g_known_pks[(tx_i * 37) % 1024];
            if (g_art.lookup(dup_pk) != null) {
                if (g_tx.insertRow(makeSyntheticRow(dup_pk, 5, &rng))) |_| {
                    unreachable; // ART MUST reject duplicate primary key!
                } else |err| {
                    if (err != error.DuplicatePrimaryKey) unreachable;
                }
            }
            g_tx.abort() catch unreachable;
            // Verify Undo completely removed temp_pk from ART
            if (g_art.lookup(temp_pk) != null) unreachable;
        } else if (mode == 2) {
            // Point updates via ART lookup -> RowGroup patch
            for (0..3) |k| {
                const idx = @as(usize, @intCast(splitmix64(&rng) % known_len));
                const pk = g_known_pks[idx];
                if (g_art.lookup(pk)) |rid| {
                    const old = g_table.getRow(rid);
                    g_tx.updateByPk(pk, old.cust_id + 17, (old.category + 1) & 15, old.amount + 750, (old.region + 1) & 7) catch unreachable;
                }
                _ = k;
            }
            g_tx.commit() catch unreachable;
        } else if (mode == 3) {
            // Explicit rollback after an update + delete: verify full before-image restoration
            const idx = @as(usize, @intCast(splitmix64(&rng) % known_len));
            const pk = g_known_pks[idx];
            if (g_art.lookup(pk)) |rid| {
                const snap = g_table.getRow(rid);
                g_tx.updateByPk(pk, snap.cust_id + 999, 7, snap.amount + 99999, 3) catch unreachable;
                g_tx.deleteByPk(pk) catch unreachable;
                g_tx.abort() catch unreachable;
                const after_rid = g_art.lookup(pk) orelse unreachable;
                const restored = g_table.getRow(after_rid);
                if (restored.amount != snap.amount or restored.cust_id != snap.cust_id) unreachable;
            } else {
                g_tx.abort() catch unreachable;
            }
        } else {
            // Committed batch deletes exercising ART adaptive node shrinking
            for (0..6) |_| {
                const idx = @as(usize, @intCast(splitmix64(&rng) % known_len));
                const pk = g_known_pks[idx];
                if (g_art.lookup(pk) != null) {
                    g_tx.deleteByPk(pk) catch unreachable;
                }
            }
            g_tx.commit() catch unreachable;
        }
    }

    // ------------------------------------------------------------------------
    // Phase 4: ART Lexicographic Range Scans (verify sorted key order & exact matches)
    // ------------------------------------------------------------------------
    var total_range_hits: u64 = 0;
    for (1..6) |band| {
        const lo: u64 = (@as(u64, @intCast(band)) << 40) | 0x0000_0010_0000;
        const hi: u64 = (@as(u64, @intCast(band)) << 40) | 0x0000_0060_FFFF;
        const n_found = g_art.rangeScan(lo, hi, &g_scan_keys, &g_scan_rows);
        total_range_hits += n_found;
        for (0..n_found) |i| {
            if (i > 0 and g_scan_keys[i] <= g_scan_keys[i - 1]) unreachable; // strictly ascending!
            const row = g_table.getRow(g_scan_rows[i]);
            if (row.pk != g_scan_keys[i] or !g_table.isRowLive(g_scan_rows[i])) unreachable;
            hasher.update(std.mem.asBytes(&row.pk));
            hasher.update(std.mem.asBytes(&row.amount));
        }
    }
    hasher.update(std.mem.asBytes(&total_range_hits));

    // ------------------------------------------------------------------------
    // Phase 5: Refresh Zone Maps, Re-Compress Modified RowGroups & Run Vectorized OLAP
    // ------------------------------------------------------------------------
    g_table.refreshAllZoneMaps();
    for (0..g_table.num_rowgroups) |i| {
        if (!g_table.rowgroups[i].has_compressed and g_table.rowgroups[i].count > 0) {
            const cb = g_table.rowgroups[i].compress();
            hasher.update(std.mem.asBytes(&cb));
            const dh = g_table.rowgroups[i].verifyDecompression();
            hasher.update(std.mem.asBytes(&dh));
        }
    }

    const queries = [_]rg_mod.QueryFilter{
        .{ .min_cust = 0, .max_cust = 2100, .min_amount = 10000, .region_mask = 0x55 },
        .{ .min_cust = 2000, .max_cust = 4100, .min_amount = 25000, .region_mask = 0xAA },
        .{ .min_cust = 4000, .max_cust = 6100, .min_amount = 40000, .region_mask = 0xFF },
        .{ .min_cust = 6000, .max_cust = 9500, .min_amount = 55000, .region_mask = 0x0F },
        .{ .min_cust = 0, .max_cust = 12000, .min_amount = 30000, .region_mask = 0xF0 },
        .{ .min_cust = 1500, .max_cust = 7500, .min_amount = 0, .region_mask = 0xFF },
    };

    var total_skipped: u64 = 0;
    for (queries) |q| {
        g_table.executeVectorizedQuery(q, &g_qres);
        total_skipped += g_qres.rowgroups_skipped;
        hasher.update(std.mem.asBytes(&g_qres.rowgroups_skipped));
        hasher.update(std.mem.asBytes(&g_qres.rowgroups_scanned));
        hasher.update(std.mem.asBytes(&g_qres.matched_rows));
        for (g_qres.groups) |g| {
            if (g.count > 0) {
                hasher.update(std.mem.asBytes(&g.count));
                hasher.update(std.mem.asBytes(&g.sum_amount));
                hasher.update(std.mem.asBytes(&g.min_amount));
                hasher.update(std.mem.asBytes(&g.max_amount));
            }
        }
    }
    if (total_skipped == 0) unreachable; // Zone map pruning MUST skip non-matching RowGroups!

    // ------------------------------------------------------------------------
    // Phase 6: WAL CRC32 Integrity & Full Crash-Recovery Replay Verification
    // ------------------------------------------------------------------------
    const replay_hash = g_tx.verifyWalAndReplay(&g_shadow_table, &g_shadow_art, &g_committed_bits);
    hasher.update(std.mem.asBytes(&replay_hash));

    // Include ART adaptive transition stats & transaction telemetry
    hasher.update(std.mem.asBytes(&g_art.live_keys));
    hasher.update(std.mem.asBytes(&g_art.promotions));
    hasher.update(std.mem.asBytes(&g_art.demotions));
    hasher.update(std.mem.asBytes(&g_tx.committed_txs));
    hasher.update(std.mem.asBytes(&g_tx.aborted_txs));
    hasher.update(std.mem.asBytes(&g_tx.pk_conflicts));

    return hasher.final();
}
