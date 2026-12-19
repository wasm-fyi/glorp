const std = @import("std");
const pg = @import("page.zig");
const env_mod = @import("env.zig");

var g_env: env_mod.Env = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn mixHash(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn formatAccountKey(buf: *[16]u8, acct_id: u64) []const u8 {
    buf[0] = 'A';
    buf[1] = 'C';
    buf[2] = 'C';
    buf[3] = ':';
    std.mem.writeInt(u64, buf[4..12], acct_id, .big);
    std.mem.writeInt(u32, buf[12..16], @truncate(acct_id ^ 0x5A3C_96A5), .big);
    return buf[0..16];
}

fn formatLedgerKey(buf: *[20]u8, tx_seq: u64, acct_id: u64) []const u8 {
    buf[0] = 'L';
    buf[1] = 'D';
    buf[2] = 'G';
    buf[3] = ':';
    std.mem.writeInt(u64, buf[4..12], tx_seq, .big);
    std.mem.writeInt(u64, buf[12..20], acct_id, .big);
    return buf[0..20];
}

fn formatSecKey(buf: *[20]u8, shard: u32, acct_id: u64) []const u8 {
    buf[0] = 'S';
    buf[1] = 'E';
    buf[2] = 'C';
    buf[3] = ':';
    std.mem.writeInt(u32, buf[4..8], shard, .big);
    std.mem.writeInt(u64, buf[8..16], acct_id, .big);
    std.mem.writeInt(u32, buf[16..20], shard ^ 0x1357_9BDF, .big);
    return buf[0..20];
}

fn formatAccountVal(buf: *[48]u8, balance: i64, ver: u32, shard: u32, rng: u64) []const u8 {
    std.mem.writeInt(i64, buf[0..8], balance, .little);
    std.mem.writeInt(u32, buf[8..12], ver, .little);
    std.mem.writeInt(u32, buf[12..16], shard, .little);
    std.mem.writeInt(u64, buf[16..24], rng, .little);
    const extra_len: usize = 24 + @as(usize, @intCast(rng & 15));
    for (24..extra_len) |i| {
        buf[i] = @truncate((rng >> @intCast((i & 7) * 8)) ^ @as(u64, @intCast(i * 19)));
    }
    return buf[0..extra_len];
}

export fn benchmark() u64 {
    g_env.reset();

    var rng: u64 = 0x243F_6A88_85A3_08D3;
    var checksum: u64 = 0xcbf29ce484222325;
    var ledger_seq: u64 = 1;

    var kbuf: [16]u8 = undefined;
    var lbuf: [20]u8 = undefined;
    var sbuf: [20]u8 = undefined;
    var vbuf: [48]u8 = undefined;

    // =========================================================================
    // Phase 1: Bulk load 1,600 accounts + secondary index across 8 ACID txns
    // =========================================================================
    for (0..8) |batch| {
        var wtx = g_env.beginWrite();
        for (0..200) |j| {
            const acct_id: u64 = @intCast(batch * 200 + j + 1);
            const r = splitmix64(&rng);
            const shard: u32 = @truncate(r & 15);
            const bal: i64 = @intCast(100_000 + (r % 900_000));

            const ak = formatAccountKey(&kbuf, acct_id);
            const av = formatAccountVal(&vbuf, bal, 1, shard, r);
            wtx.put(env_mod.DB_ACCOUNTS, ak, av);

            const sk = formatSecKey(&sbuf, shard, acct_id);
            wtx.put(env_mod.DB_SEC_INDEX, sk, ak);
        }
        wtx.commit();
    }

    // Verify dual alternating meta-page checksums after Phase 1
    if (!g_env.pager.slab[0].metaConst().verify() or !g_env.pager.slab[1].metaConst().verify()) {
        @trap();
    }

    // =========================================================================
    // Phase 2: Pin MVCC Reader Snapshot R1 at txnid = 9 (1,600 accounts)
    // =========================================================================
    var r1 = g_env.beginRead();
    const r1_baseline = r1.verifyAll(env_mod.DB_ACCOUNTS);
    checksum = mixHash(checksum, r1.meta.txnid);
    checksum = mixHash(checksum, r1_baseline.count);
    checksum = mixHash(checksum, r1_baseline.hash);

    // =========================================================================
    // Phase 3: 12 OLTP write txns (transfers, new accounts, ledger entries, deletes)
    //          while MVCC reader R1 remains pinned -> shadow pages preserved!
    // =========================================================================
    var next_acct: u64 = 1601;
    for (0..12) |step| {
        var wtx = g_env.beginWrite();

        // 40 account balance transfers + ledger appends
        for (0..40) |_| {
            const r = splitmix64(&rng);
            const src_id: u64 = 1 + (r % 1600);
            const dst_id: u64 = 1 + ((r >> 17) % 1600);
            const amt: i64 = @intCast(50 + ((r >> 33) % 2500));

            const sk = formatAccountKey(&kbuf, src_id);
            if (wtx.get(env_mod.DB_ACCOUNTS, sk)) |old_val| {
                const old_bal = std.mem.readInt(i64, old_val[0..8], .little);
                const old_ver = std.mem.readInt(u32, old_val[8..12], .little);
                const old_shard = std.mem.readInt(u32, old_val[12..16], .little);
                const nv = formatAccountVal(&vbuf, old_bal - amt, old_ver + 1, old_shard, r);
                wtx.put(env_mod.DB_ACCOUNTS, sk, nv);

                const lk = formatLedgerKey(&lbuf, ledger_seq, src_id);
                ledger_seq += 1;
                wtx.put(env_mod.DB_LEDGER, lk, nv[0..24]);
            }

            const dk = formatAccountKey(&kbuf, dst_id);
            if (wtx.get(env_mod.DB_ACCOUNTS, dk)) |old_val| {
                const old_bal = std.mem.readInt(i64, old_val[0..8], .little);
                const old_ver = std.mem.readInt(u32, old_val[8..12], .little);
                const old_shard = std.mem.readInt(u32, old_val[12..16], .little);
                const nv = formatAccountVal(&vbuf, old_bal + amt, old_ver + 1, old_shard, r ^ 0xFFFF);
                wtx.put(env_mod.DB_ACCOUNTS, dk, nv);
            }
        }

        // Insert 25 fresh accounts
        for (0..25) |_| {
            const r = splitmix64(&rng);
            const shard: u32 = @truncate(r & 15);
            const bal: i64 = @intCast(250_000 + (r % 500_000));
            const ak = formatAccountKey(&kbuf, next_acct);
            const av = formatAccountVal(&vbuf, bal, 1, shard, r);
            wtx.put(env_mod.DB_ACCOUNTS, ak, av);
            const sk = formatSecKey(&sbuf, shard, next_acct);
            wtx.put(env_mod.DB_SEC_INDEX, sk, ak);
            next_acct += 1;
        }

        // Delete 20 accounts & secondary index entries (triggers CoW merges)
        for (0..20) |d| {
            const del_id: u64 = 1 + @as(u64, @intCast(step * 45 + d * 2));
            const dk = formatAccountKey(&kbuf, del_id);
            if (wtx.get(env_mod.DB_ACCOUNTS, dk)) |old_val| {
                const old_shard = std.mem.readInt(u32, old_val[12..16], .little);
                const sk = formatSecKey(&sbuf, old_shard, del_id);
                _ = wtx.del(env_mod.DB_SEC_INDEX, sk);
                _ = wtx.del(env_mod.DB_ACCOUNTS, dk);
            }
        }

        wtx.commit();
    }

    // =========================================================================
    // Phase 4: Aborted Write Transactions (Verify zero phantom mutations!)
    // =========================================================================
    const pre_abort_txnid = g_env.pager.activeMeta().txnid;
    for (0..4) |ab| {
        var wtx = g_env.beginWrite();
        for (0..30) |k| {
            const fake_id: u64 = 900_000 + @as(u64, @intCast(ab * 100 + k));
            const ak = formatAccountKey(&kbuf, fake_id);
            const av = formatAccountVal(&vbuf, -999_999, 99, 7, fake_id);
            wtx.put(env_mod.DB_ACCOUNTS, ak, av);
            _ = wtx.del(env_mod.DB_ACCOUNTS, formatAccountKey(&kbuf, 500 + @as(u64, @intCast(k))));
        }
        wtx.abort();
    }
    if (g_env.pager.activeMeta().txnid != pre_abort_txnid) @trap();

    // =========================================================================
    // Phase 5: Pin MVCC Reader Snapshot R2 & Verify Snapshot Isolation vs R1!
    // =========================================================================
    var r2 = g_env.beginRead();
    // Confirm R1 STILL observes exact pre-Phase-3 hash and count!
    const r1_recheck = r1.verifyAll(env_mod.DB_ACCOUNTS);
    if (r1_recheck.count != r1_baseline.count or r1_recheck.hash != r1_baseline.hash) {
        @trap(); // MVCC snapshot isolation broken!
    }
    // Confirm aborted phantom key does NOT exist in R2
    if (r2.get(env_mod.DB_ACCOUNTS, formatAccountKey(&kbuf, 900_000)) != null) {
        @trap();
    }
    const r2_snap = r2.verifyAll(env_mod.DB_ACCOUNTS);
    checksum = mixHash(checksum, r2.meta.txnid);
    checksum = mixHash(checksum, r2_snap.count);
    checksum = mixHash(checksum, r2_snap.hash);
    checksum = mixHash(checksum, g_env.readers.activeCount());

    // Release R1 -> unlocks MVCC reclamation for all pages freed before R2!
    r1.close();

    // =========================================================================
    // Phase 6: 16 More Write Transactions Exercising MVCC Page Reclamation
    // =========================================================================
    for (0..16) |step| {
        var wtx = g_env.beginWrite();
        for (0..35) |_| {
            const r = splitmix64(&rng);
            const id: u64 = 1 + (r % next_acct);
            const ak = formatAccountKey(&kbuf, id);
            if (wtx.get(env_mod.DB_ACCOUNTS, ak)) |old_val| {
                const bal = std.mem.readInt(i64, old_val[0..8], .little);
                const ver = std.mem.readInt(u32, old_val[8..12], .little);
                const shard = std.mem.readInt(u32, old_val[12..16], .little);
                const nv = formatAccountVal(&vbuf, bal +% @as(i64, @intCast(step * 17 + 1)), ver + 1, shard, r);
                wtx.put(env_mod.DB_ACCOUNTS, ak, nv);
            } else {
                const shard: u32 = @truncate(r & 15);
                const nv = formatAccountVal(&vbuf, 55_000, 1, shard, r);
                wtx.put(env_mod.DB_ACCOUNTS, ak, nv);
                wtx.put(env_mod.DB_SEC_INDEX, formatSecKey(&sbuf, shard, id), ak);
            }
        }
        // Delete 15 ledger entries from the beginning
        for (0..15) |d| {
            const seq: u64 = 1 + @as(u64, @intCast(step * 12 + d));
            const lo = formatLedgerKey(&lbuf, seq, 0);
            var cur = @import("btree.zig").Cursor.init(&g_env.pager);
            if (cur.seekGe(&wtx.staging.dbs[env_mod.DB_LEDGER], lo)) {
                var del_k: [20]u8 = undefined;
                const ck = cur.currentKey();
                @memcpy(del_k[0..ck.len], ck);
                _ = wtx.del(env_mod.DB_LEDGER, del_k[0..ck.len]);
            }
        }
        wtx.commit();
    }

    // Verify R2 STILL sees exact snapshot from Phase 5 despite Phase 6 reclamation & writes!
    const r2_recheck = r2.verifyAll(env_mod.DB_ACCOUNTS);
    if (r2_recheck.count != r2_snap.count or r2_recheck.hash != r2_snap.hash) {
        @trap();
    }
    r2.close();

    // =========================================================================
    // Phase 7: Final Read Transaction — Point Lookups, Forward/Reverse Scans,
    //          Page Checksum Verification & Final XxHash64 Digest
    // =========================================================================
    var r3 = g_env.beginRead();
    defer r3.close();

    // Point lookups (hits & misses)
    var hits: u64 = 0;
    for (0..1000) |_| {
        const r = splitmix64(&rng);
        const probe_id: u64 = 1 + (r % (next_acct + 400));
        if (r3.get(env_mod.DB_ACCOUNTS, formatAccountKey(&kbuf, probe_id))) |v| {
            hits += 1;
            checksum = mixHash(checksum, std.hash.XxHash64.hash(0, v));
        }
    }
    checksum = mixHash(checksum, hits);

    // Secondary index shard range scans
    for (0..16) |shard_i| {
        const shard: u32 = @intCast(shard_i);
        var lo_s: [20]u8 = undefined;
        var hi_s: [20]u8 = undefined;
        const lo = formatSecKey(&lo_s, shard, 0);
        const hi = formatSecKey(&hi_s, shard, 0xFFFF_FFFF_FFFF_FFFF);
        const rs = r3.rangeScan(env_mod.DB_SEC_INDEX, lo, hi);
        checksum = mixHash(checksum, rs.count);
        checksum = mixHash(checksum, rs.hash);
    }

    // Reverse cursor scans on Accounts & Ledger
    const rev_acc = r3.reverseScan(env_mod.DB_ACCOUNTS, 128);
    const rev_ldg = r3.reverseScan(env_mod.DB_LEDGER, 128);
    checksum = mixHash(checksum, rev_acc.count);
    checksum = mixHash(checksum, rev_acc.hash);
    checksum = mixHash(checksum, rev_ldg.count);
    checksum = mixHash(checksum, rev_ldg.hash);

    // Full structural order & integrity verification across all 3 sub-databases
    inline for (0..pg.NUM_DBS) |dbi| {
        const stats = r3.verifyAll(dbi);
        checksum = mixHash(checksum, stats.count);
        checksum = mixHash(checksum, stats.hash);
    }

    // Mix engine telemetry (reclaimed pages, committed txns, CoW copy counts)
    checksum = mixHash(checksum, r3.meta.txnid);
    checksum = mixHash(checksum, r3.meta.committed_txns);
    checksum = mixHash(checksum, r3.meta.reclaimed_total);
    checksum = mixHash(checksum, g_env.pager.cow_copies);
    return checksum;
}
