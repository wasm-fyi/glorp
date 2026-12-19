const std = @import("std");
const types = @import("types.zig");
const merkle = @import("merkle.zig");

const MAX_POSTINGS = types.MAX_POSTINGS;
const MAX_TXS = types.MAX_TXS;
const NUM_ACCOUNTS = types.NUM_ACCOUNTS;
const NUM_CURRENCIES = types.NUM_CURRENCIES;
const JournalPosting = types.JournalPosting;
const AccountMeta = types.AccountMeta;
const AccountClass = types.AccountClass;
const Side = types.Side;
const MerkleTree = merkle.MerkleTree;
const MerkleProof = types.MerkleProof;

pub const AuditableLedger = struct {
    postings: [MAX_POSTINGS]JournalPosting,
    posting_count: usize,
    tx_count: usize,
    chain_hash: u64,
    accounts: [NUM_ACCOUNTS]AccountMeta,
    ccy_debits: [NUM_CURRENCIES]i128,
    ccy_credits: [NUM_CURRENCIES]i128,
    tree: MerkleTree,
    merkle_root: [32]u8,
    mmr_checkpoint_hashes: [4][32]u8,

    pub fn reset(self: *AuditableLedger) void {
        self.posting_count = 0;
        self.tx_count = 0;
        self.chain_hash = 0x4c4544474552_3634;
        self.tree.reset();

        for (0..NUM_CURRENCIES) |c| {
            self.ccy_debits[c] = 0;
            self.ccy_credits[c] = 0;
        }
        for (0..NUM_ACCOUNTS) |i| {
            const cls: AccountClass = switch (i % 5) {
                0 => .asset,
                1 => .liability,
                2 => .equity,
                3 => .revenue,
                else => .expense,
            };
            self.accounts[i] = .{
                .class = cls,
                .currency = @intCast(i % NUM_CURRENCIES),
                .debit_total = 0,
                .credit_total = 0,
                .posting_count = 0,
            };
        }
    }

    /// Commits a balanced 4-leg journal transaction (2 debits + 2 credits in same currency),
    /// enforces zero-imbalance invariant, links the hash chain, and appends its SHA-256 leaf.
    pub fn commitBalancedQuadTx(
        self: *AuditableLedger,
        tx_id: u64,
        ts_ns: u64,
        ccy: u8,
        dr_acc0: u32,
        dr_acc1: u32,
        cr_acc0: u32,
        cr_acc1: u32,
        amt0: i64,
        amt1: i64,
        counterparty: u32,
        memo: u32,
    ) bool {
        if (self.posting_count + 4 > MAX_POSTINGS or self.tx_count >= MAX_TXS) {
            return false;
        }
        const total_dr: i64 = amt0 + amt1;
        const cr_amt0: i64 = @divTrunc(total_dr * 3, 5);
        const cr_amt1: i64 = total_dr - cr_amt0;
        if (amt0 <= 0 or amt1 <= 0 or cr_amt0 + cr_amt1 != total_dr) {
            return false;
        }

        const base = self.posting_count;
        const legs = [4]struct { acc: u32, side: Side, amt: i64 }{
            .{ .acc = dr_acc0, .side = .debit, .amt = amt0 },
            .{ .acc = dr_acc1, .side = .debit, .amt = amt1 },
            .{ .acc = cr_acc0, .side = .credit, .amt = cr_amt0 },
            .{ .acc = cr_acc1, .side = .credit, .amt = cr_amt1 },
        };

        var tx_buf: [4 * @sizeOf(JournalPosting)]u8 = undefined;
        var offset: usize = 0;

        for (0..4) |k| {
            const seq = @as(u64, base + k);
            const leg = legs[k];
            const rec = JournalPosting{
                .seq_id = seq,
                .tx_id = tx_id,
                .timestamp_ns = ts_ns + @as(u64, k),
                .prev_chain_hash = self.chain_hash,
                .amount_cents = leg.amt,
                .account_id = leg.acc,
                .counterparty_id = counterparty,
                .memo_code = memo +% @as(u32, @intCast(k)),
                .currency = ccy,
                .side = @intFromEnum(leg.side),
                .flags = 0x0001,
                .pad = 0,
            };
            self.postings[base + k] = rec;

            // Update general ledger account & currency trial balance
            var acc_meta = &self.accounts[leg.acc];
            acc_meta.posting_count += 1;
            if (leg.side == .debit) {
                acc_meta.debit_total += leg.amt;
                self.ccy_debits[ccy] += leg.amt;
            } else {
                acc_meta.credit_total += leg.amt;
                self.ccy_credits[ccy] += leg.amt;
            }

            // Rolling Wyhash chain link
            const rec_bytes = std.mem.asBytes(&rec);
            self.chain_hash = std.hash.Wyhash.hash(self.chain_hash, rec_bytes);
            @memcpy(tx_buf[offset .. offset + @sizeOf(JournalPosting)], rec_bytes);
            offset += @sizeOf(JournalPosting);
        }

        self.posting_count += 4;

        // Compute SHA-256 Merkle leaf for this 256-byte transaction bundle
        const leaf = MerkleTree.hashLeaf(&tx_buf);
        self.tree.appendLeaf(leaf);
        self.tx_count += 1;

        if (self.tx_count == 65_536) {
            self.mmr_checkpoint_hashes[0] = self.tree.bagMmrPeaks();
        } else if (self.tx_count == 131_072) {
            self.mmr_checkpoint_hashes[1] = self.tree.bagMmrPeaks();
        } else if (self.tx_count == 196_608) {
            self.mmr_checkpoint_hashes[2] = self.tree.bagMmrPeaks();
        } else if (self.tx_count == MAX_TXS) {
            self.mmr_checkpoint_hashes[3] = self.tree.bagMmrPeaks();
        }
        return true;
    }

    pub fn finalizeAndAudit(self: *AuditableLedger) AuditReport {
        self.merkle_root = self.tree.buildFullTree();

        var report = AuditReport{
            .trial_balance_ok = true,
            .mmr_root_matches = std.mem.eql(u8, &self.merkle_root, &self.mmr_checkpoint_hashes[3]),
            .proofs_verified = 0,
            .tamper_caught = 0,
            .total_volume_cents = 0,
        };

        // 1. Verify global double-entry trial balance invariant across all currencies & accounts
        var acc_dr: i128 = 0;
        var acc_cr: i128 = 0;
        for (0..NUM_ACCOUNTS) |i| {
            acc_dr += self.accounts[i].debit_total;
            acc_cr += self.accounts[i].credit_total;
        }
        if (acc_dr != acc_cr) {
            report.trial_balance_ok = false;
        }
        for (0..NUM_CURRENCIES) |c| {
            if (self.ccy_debits[c] != self.ccy_credits[c]) {
                report.trial_balance_ok = false;
            }
            report.total_volume_cents += @intCast(self.ccy_debits[c] & 0x7fff_ffff_ffff_ffff);
        }

        // 2. Generate and cryptographically verify 2,048 Merkle inclusion proofs across the 262,144 txs
        var proof: MerkleProof = undefined;
        const step: usize = MAX_TXS / 2048;
        var idx: usize = 0;
        while (idx < MAX_TXS) : (idx += step) {
            const p_base = idx * 4;
            const bundle_bytes = std.mem.sliceAsBytes(self.postings[p_base .. p_base + 4]);
            const recomputed_leaf = MerkleTree.hashLeaf(bundle_bytes);
            self.tree.generateInclusionProof(@intCast(idx), &proof);
            if (MerkleTree.verifyInclusionProof(&self.merkle_root, &recomputed_leaf, &proof)) {
                report.proofs_verified += 1;
            }

            // Negative tamper-detection check every 16th sampled transaction
            if (((idx / step) & 15) == 0) {
                self.postings[p_base].amount_cents +%= 1;
                const tampered_leaf = MerkleTree.hashLeaf(std.mem.sliceAsBytes(self.postings[p_base .. p_base + 4]));
                if (!MerkleTree.verifyInclusionProof(&self.merkle_root, &tampered_leaf, &proof)) {
                    report.tamper_caught += 1;
                }
                self.postings[p_base].amount_cents -%= 1;
            }
        }

        return report;
    }
};

pub const AuditReport = struct {
    trial_balance_ok: bool,
    mmr_root_matches: bool,
    proofs_verified: u32,
    tamper_caught: u32,
    total_volume_cents: u64,
};
