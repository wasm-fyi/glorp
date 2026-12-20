const std = @import("std");
const types = @import("types.zig");
const ledger_mod = @import("ledger.zig");

const MAX_TXS = types.MAX_TXS;
const NUM_ACCOUNTS = types.NUM_ACCOUNTS;
const NUM_CURRENCIES = types.NUM_CURRENCIES;
const AuditableLedger = ledger_mod.AuditableLedger;

/// Static Memory64 ledger instance (~96 MiB backing 1,048,576 journal postings + Merkle tree).
var g_ledger: AuditableLedger = undefined;

const Rng = struct {
    state: u64,

    inline fn next(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }
};

export fn benchmark() callconv(.c) u64 {
    g_ledger.reset();

    var rng = Rng{ .state = 0x5A49_474D_4552_4B4C };
    var ts_ns: u64 = 1_765_000_000_000_000_000;

    for (0..MAX_TXS) |tx_i| {
        ts_ns +%= 12_500 + (rng.next() & 0x3fff);
        const ccy: u8 = @intCast(tx_i % NUM_CURRENCIES);
        // Select distinct accounts matching currency
        const base_dr0: u32 = @intCast(((rng.next() % 64) * NUM_CURRENCIES) + ccy);
        const base_dr1: u32 = @intCast((((rng.next() % 63) + 1) * NUM_CURRENCIES + base_dr0) % NUM_ACCOUNTS);
        const base_cr0: u32 = @intCast((((rng.next() % 62) + 2) * NUM_CURRENCIES + base_dr0) % NUM_ACCOUNTS);
        const base_cr1: u32 = @intCast((((rng.next() % 61) + 3) * NUM_CURRENCIES + base_dr0) % NUM_ACCOUNTS);

        const amt0: i64 = @intCast(1_000 + (rng.next() % 2_500_000));
        const amt1: i64 = @intCast(500 + (rng.next() % 950_000));
        const counterparty: u32 = @intCast(1000 + (rng.next() % 4096));
        const memo: u32 = @intCast(rng.next() & 0xffff_ffff);

        _ = g_ledger.commitBalancedQuadTx(
            @intCast(tx_i + 1),
            ts_ns,
            ccy,
            base_dr0,
            base_dr1,
            base_cr0,
            base_cr1,
            amt0,
            amt1,
            counterparty,
            memo,
        );
    }

    const report = g_ledger.finalizeAndAudit();

    var h = std.hash.Wyhash.hash(0x4155444954_4442, &g_ledger.merkle_root);
    for (0..4) |c| {
        h = std.hash.Wyhash.hash(h, &g_ledger.mmr_checkpoint_hashes[c]);
    }
    h = std.hash.Wyhash.hash(h, std.mem.asBytes(&g_ledger.chain_hash));
    h = std.hash.Wyhash.hash(h, std.mem.asBytes(&report.total_volume_cents));
    h ^= (@as(u64, report.proofs_verified) << 32) | @as(u64, report.tamper_caught);
    if (report.trial_balance_ok) h ^= 0x1111_2222_3333_4444;
    if (report.mmr_root_matches) h ^= 0x5555_6666_7777_8888;
    return h;
}
