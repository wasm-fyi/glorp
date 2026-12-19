//! Blake3-backed Merkle tree commitments, decommitment path verification,
//! and Fiat-Shamir transcript (using Zig std.crypto.hash.Blake3).

const std = @import("std");
const Blake3 = std.crypto.hash.Blake3;
const gl = @import("goldilocks.zig");
const Fp = gl.Fp;
const Fp2 = gl.Fp2;

pub const Digest = [32]u8;
pub const MAX_DEPTH: usize = 12;

pub fn hashLeaf(payload: []const u8) Digest {
    var h = Blake3.init(.{});
    const tag: [1]u8 = .{0x00};
    h.update(&tag);
    h.update(payload);
    var out: Digest = undefined;
    h.final(&out);
    return out;
}

pub fn hashNode(left: Digest, right: Digest) Digest {
    var h = Blake3.init(.{});
    const tag: [1]u8 = .{0x01};
    h.update(&tag);
    h.update(&left);
    h.update(&right);
    var out: Digest = undefined;
    h.final(&out);
    return out;
}

pub fn hashFpSlice(elems: []const Fp) Digest {
    var h = Blake3.init(.{});
    const tag: [1]u8 = .{0x00};
    h.update(&tag);
    var buf: [8]u8 = undefined;
    for (elems) |e| {
        std.mem.writeInt(u64, &buf, e.canonical(), .little);
        h.update(&buf);
    }
    var out: Digest = undefined;
    h.final(&out);
    return out;
}

pub fn hashFp2Pair(a: Fp2, b: Fp2) Digest {
    var h = Blake3.init(.{});
    const tag: [1]u8 = .{0x00};
    h.update(&tag);
    var buf: [32]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], a.c0.canonical(), .little);
    std.mem.writeInt(u64, buf[8..16], a.c1.canonical(), .little);
    std.mem.writeInt(u64, buf[16..24], b.c0.canonical(), .little);
    std.mem.writeInt(u64, buf[24..32], b.c1.canonical(), .little);
    h.update(&buf);
    var out: Digest = undefined;
    h.final(&out);
    return out;
}

pub fn hashFp2Single(a: Fp2) Digest {
    var h = Blake3.init(.{});
    const tag: [1]u8 = .{0x00};
    h.update(&tag);
    var buf: [16]u8 = undefined;
    std.mem.writeInt(u64, buf[0..8], a.c0.canonical(), .little);
    std.mem.writeInt(u64, buf[8..16], a.c1.canonical(), .little);
    h.update(&buf);
    var out: Digest = undefined;
    h.final(&out);
    return out;
}

pub const MerklePath = struct {
    depth: u8,
    siblings: [MAX_DEPTH]Digest,
};

/// Flat binary heap Merkle tree stored in a caller-provided memory64 slice
/// of length `2 * num_leaves` (root at index 1, leaves at `num_leaves .. 2*num_leaves`).
pub const MerkleTree = struct {
    num_leaves: usize,
    depth: u8,
    nodes: []Digest,

    pub fn build(nodes: []Digest, num_leaves: usize, depth: u8) MerkleTree {
        std.debug.assert(nodes.len >= 2 * num_leaves);
        var i: usize = num_leaves - 1;
        while (i >= 1) : (i -= 1) {
            nodes[i] = hashNode(nodes[2 * i], nodes[2 * i + 1]);
            if (i == 1) break;
        }
        return .{
            .num_leaves = num_leaves,
            .depth = depth,
            .nodes = nodes,
        };
    }

    pub fn root(self: *const MerkleTree) Digest {
        return self.nodes[1];
    }

    pub fn open(self: *const MerkleTree, leaf_idx: usize) MerklePath {
        var path: MerklePath = .{
            .depth = self.depth,
            .siblings = undefined,
        };
        var idx = self.num_leaves + leaf_idx;
        for (0..self.depth) |lvl| {
            path.siblings[lvl] = self.nodes[idx ^ 1];
            idx >>= 1;
        }
        return path;
    }
};

pub fn verifyPath(expected_root: Digest, leaf_hash: Digest, leaf_idx: usize, path: *const MerklePath) bool {
    var cur = leaf_hash;
    var idx = leaf_idx;
    for (0..path.depth) |lvl| {
        const sib = path.siblings[lvl];
        if ((idx & 1) == 0) {
            cur = hashNode(cur, sib);
        } else {
            cur = hashNode(sib, cur);
        }
        idx >>= 1;
    }
    return std.mem.eql(u8, &cur, &expected_root);
}

/// Blake3 Fiat-Shamir Transcript with sponge-like state chaining.
pub const Transcript = struct {
    state: Digest,
    counter: u64,

    pub fn init(domain_sep: []const u8) Transcript {
        var h = Blake3.init(.{});
        h.update("GLORP-STARK-FRI-V3:");
        h.update(domain_sep);
        var st: Digest = undefined;
        h.final(&st);
        return .{ .state = st, .counter = 0 };
    }

    pub fn absorbBytes(self: *Transcript, label: []const u8, data: []const u8) void {
        var h = Blake3.init(.{});
        h.update(&self.state);
        h.update(label);
        h.update(data);
        h.final(&self.state);
        self.counter = 0;
    }

    pub fn absorbDigest(self: *Transcript, label: []const u8, d: Digest) void {
        self.absorbBytes(label, &d);
    }

    pub fn absorbFp(self: *Transcript, label: []const u8, x: Fp) void {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, x.canonical(), .little);
        self.absorbBytes(label, &buf);
    }

    pub fn absorbFp2(self: *Transcript, label: []const u8, x: Fp2) void {
        var buf: [16]u8 = undefined;
        std.mem.writeInt(u64, buf[0..8], x.c0.canonical(), .little);
        std.mem.writeInt(u64, buf[8..16], x.c1.canonical(), .little);
        self.absorbBytes(label, &buf);
    }

    fn squeeze32(self: *Transcript) Digest {
        var h = Blake3.init(.{});
        h.update(&self.state);
        var ctr_buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &ctr_buf, self.counter, .little);
        h.update(&ctr_buf);
        self.counter += 1;
        var out: Digest = undefined;
        h.final(&out);
        return out;
    }

    pub fn challengeFp2(self: *Transcript) Fp2 {
        const bytes = self.squeeze32();
        const r0 = std.mem.readInt(u64, bytes[0..8], .little);
        const r1 = std.mem.readInt(u64, bytes[8..16], .little);
        // Reduce uniformly into [0, P)
        const c0 = if (r0 >= gl.P) r0 - gl.P else r0;
        const c1 = if (r1 >= gl.P) r1 - gl.P else r1;
        return .{ .c0 = .{ .v = c0 }, .c1 = .{ .v = c1 } };
    }

    pub fn challengeU64(self: *Transcript) u64 {
        const bytes = self.squeeze32();
        return std.mem.readInt(u64, bytes[0..8], .little);
    }

    /// Grind a proof-of-work nonce such that Blake3(state || nonce) has `pow_bits` leading zero bits.
    pub fn grindPow(self: *const Transcript, pow_bits: u6) u64 {
        var nonce: u64 = 0;
        while (true) : (nonce += 1) {
            if (self.checkPow(nonce, pow_bits)) return nonce;
        }
    }

    pub fn checkPow(self: *const Transcript, nonce: u64, pow_bits: u6) bool {
        var h = Blake3.init(.{});
        h.update("POW:");
        h.update(&self.state);
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, nonce, .little);
        h.update(&buf);
        var out: Digest = undefined;
        h.final(&out);
        const w = std.mem.readInt(u64, out[0..8], .little);
        const mask: u64 = (@as(u64, 1) << pow_bits) - 1;
        return (w & mask) == 0;
    }
};
