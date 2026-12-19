const std = @import("std");
const types = @import("types.zig");

const Sha256 = std.crypto.hash.sha2.Sha256;
const MAX_TXS = types.MAX_TXS;
const TREE_HEIGHT = types.TREE_HEIGHT;
const MerkleProof = types.MerkleProof;

/// Incremental binary SHA-256 Merkle Tree + RFC-6962 domain separation.
/// Stores all 2 * MAX_TXS - 1 nodes in Memory64 (~16 MiB) for O(log N) inclusion proofs
/// and incremental bottom-up peak maintenance.
pub const MerkleTree = struct {
    // Index 1-based complete binary heap layout:
    // internal nodes [1 .. MAX_TXS - 1], leaves [MAX_TXS .. 2 * MAX_TXS - 1]
    nodes: [2 * MAX_TXS][32]u8,
    leaf_count: usize,
    mmr_peaks: [TREE_HEIGHT + 1][32]u8,
    mmr_mask: u32,

    pub fn reset(self: *MerkleTree) void {
        self.leaf_count = 0;
        self.mmr_mask = 0;
    }

    pub fn hashLeaf(payload: []const u8) [32]u8 {
        var hasher = Sha256.init(.{});
        hasher.update(&[_]u8{0x00});
        hasher.update(payload);
        var out: [32]u8 = undefined;
        hasher.final(&out);
        return out;
    }

    pub fn hashNode(left: *const [32]u8, right: *const [32]u8) [32]u8 {
        var hasher = Sha256.init(.{});
        hasher.update(&[_]u8{0x01});
        hasher.update(left);
        hasher.update(right);
        var out: [32]u8 = undefined;
        hasher.final(&out);
        return out;
    }

    /// Appends a transaction leaf hash and updates the Merkle Mountain Range peaks incrementally.
    pub fn appendLeaf(self: *MerkleTree, leaf_hash: [32]u8) void {
        const idx = self.leaf_count;
        self.nodes[MAX_TXS + idx] = leaf_hash;
        self.leaf_count = idx + 1;

        // Incremental MMR peak folding (O(1) amortized)
        var cur = leaf_hash;
        var h: u5 = 0;
        while ((self.mmr_mask & (@as(u32, 1) << h)) != 0) : (h += 1) {
            cur = hashNode(&self.mmr_peaks[h], &cur);
            self.mmr_mask &= ~(@as(u32, 1) << h);
        }
        self.mmr_peaks[h] = cur;
        self.mmr_mask |= (@as(u32, 1) << h);
    }

    /// Finalizes all internal nodes of the full binary Merkle tree and returns the root.
    pub fn buildFullTree(self: *MerkleTree) [32]u8 {
        var i: usize = MAX_TXS - 1;
        while (i >= 1) : (i -= 1) {
            self.nodes[i] = hashNode(&self.nodes[i * 2], &self.nodes[i * 2 + 1]);
        }
        return self.nodes[1];
    }

    /// Bags the incremental MMR peaks right-to-left to verify equivalence with full root when power-of-2.
    pub fn bagMmrPeaks(self: *const MerkleTree) [32]u8 {
        var has_acc = false;
        var acc: [32]u8 = @splat(0);
        var h: usize = 0;
        while (h <= TREE_HEIGHT) : (h += 1) {
            if ((self.mmr_mask & (@as(u32, 1) << @intCast(h))) != 0) {
                if (!has_acc) {
                    acc = self.mmr_peaks[h];
                    has_acc = true;
                } else {
                    acc = hashNode(&self.mmr_peaks[h], &acc);
                }
            }
        }
        return acc;
    }

    pub fn generateInclusionProof(self: *const MerkleTree, leaf_idx: u32, out: *MerkleProof) void {
        out.leaf_index = leaf_idx;
        out.depth = TREE_HEIGHT;
        var node_idx: usize = MAX_TXS + @as(usize, leaf_idx);
        var lvl: usize = 0;
        while (lvl < TREE_HEIGHT) : (lvl += 1) {
            const sibling_idx = node_idx ^ 1;
            out.siblings[lvl] = self.nodes[sibling_idx];
            out.directions[lvl] = @intCast(node_idx & 1); // 1 means current node is right child -> sibling is left
            node_idx >>= 1;
        }
    }

    pub fn verifyInclusionProof(
        root: *const [32]u8,
        leaf_hash: *const [32]u8,
        proof: *const MerkleProof,
    ) bool {
        var cur = leaf_hash.*;
        var lvl: usize = 0;
        while (lvl < proof.depth) : (lvl += 1) {
            if (proof.directions[lvl] == 0) {
                cur = hashNode(&cur, &proof.siblings[lvl]);
            } else {
                cur = hashNode(&proof.siblings[lvl], &cur);
            }
        }
        return std.mem.eql(u8, &cur, root);
    }
};
