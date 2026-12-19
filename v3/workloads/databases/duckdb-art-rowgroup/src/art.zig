//! Adaptive Radix Tree (ART) primary-key uniqueness index (Leis et al. ICDE 2013).
//! Supports Node4, SIMD-accelerated Node16, Node48, Node256, path compression,
//! tail-call lookup dispatch, adaptive growth & shrinking, and lexicographic range scans.

const std = @import("std");

pub const ArtError = error{
    DuplicateKey,
    PoolExhausted,
};

pub const NodeKind = enum(u8) {
    empty = 0,
    leaf = 1,
    node4 = 2,
    node16 = 3,
    node48 = 4,
    node256 = 5,
};

pub const NodeRef = packed struct(u32) {
    kind: NodeKind,
    index: u24,

    pub const NONE: NodeRef = .{ .kind = .empty, .index = 0 };

    pub inline fn isNone(self: NodeRef) bool {
        return self.kind == .empty;
    }
};

pub const Leaf = struct {
    key: u64,
    row_id: u32,
};

pub const Header = struct {
    prefix: [8]u8,
    prefix_len: u8,
    num_children: u16,
};

pub const Node4 = struct {
    hdr: Header,
    keys: [4]u8,
    children: [4]NodeRef,
};

pub const Node16 = struct {
    hdr: Header,
    keys: [16]u8 align(16),
    children: [16]NodeRef,
};

pub const Node48 = struct {
    hdr: Header,
    child_idx: [256]u8, // 0xFF = empty, 0..47 = index into children
    children: [48]NodeRef,
};

pub const Node256 = struct {
    hdr: Header,
    children: [256]NodeRef,
};

const MAX_LEAVES = 16384;
const MAX_N4 = 16384;
const MAX_N16 = 4096;
const MAX_N48 = 1024;
const MAX_N256 = 256;

pub inline fn encodeKeyBytes(key: u64) [8]u8 {
    var out: [8]u8 = undefined;
    std.mem.writeInt(u64, &out, key, .big);
    return out;
}

pub const ArtIndex = struct {
    root: NodeRef,
    live_keys: u32,

    leaves: [MAX_LEAVES]Leaf,
    n4_pool: [MAX_N4]Node4,
    n16_pool: [MAX_N16]Node16,
    n48_pool: [MAX_N48]Node48,
    n256_pool: [MAX_N256]Node256,

    leaf_used: u32,
    n4_used: u32,
    n16_used: u32,
    n48_used: u32,
    n256_used: u32,

    // Track structural transitions for verification stats
    promotions: u32,
    demotions: u32,

    pub fn reset(self: *ArtIndex) void {
        self.root = NodeRef.NONE;
        self.live_keys = 0;
        self.leaf_used = 0;
        self.n4_used = 0;
        self.n16_used = 0;
        self.n48_used = 0;
        self.n256_used = 0;
        self.promotions = 0;
        self.demotions = 0;
    }

    fn allocLeaf(self: *ArtIndex, key: u64, row_id: u32) ArtError!NodeRef {
        if (self.leaf_used >= MAX_LEAVES) return ArtError.PoolExhausted;
        const idx: u24 = @intCast(self.leaf_used);
        self.leaf_used += 1;
        self.leaves[idx] = .{ .key = key, .row_id = row_id };
        return .{ .kind = .leaf, .index = idx };
    }

    fn allocNode4(self: *ArtIndex) ArtError!NodeRef {
        if (self.n4_used >= MAX_N4) return ArtError.PoolExhausted;
        const idx: u24 = @intCast(self.n4_used);
        self.n4_used += 1;
        self.n4_pool[idx] = .{
            .hdr = .{ .prefix = @splat(0), .prefix_len = 0, .num_children = 0 },
            .keys = @splat(0),
            .children = @splat(NodeRef.NONE),
        };
        return .{ .kind = .node4, .index = idx };
    }

    fn allocNode16(self: *ArtIndex) ArtError!NodeRef {
        if (self.n16_used >= MAX_N16) return ArtError.PoolExhausted;
        const idx: u24 = @intCast(self.n16_used);
        self.n16_used += 1;
        self.n16_pool[idx] = .{
            .hdr = .{ .prefix = @splat(0), .prefix_len = 0, .num_children = 0 },
            .keys = @splat(0),
            .children = @splat(NodeRef.NONE),
        };
        return .{ .kind = .node16, .index = idx };
    }

    fn allocNode48(self: *ArtIndex) ArtError!NodeRef {
        if (self.n48_used >= MAX_N48) return ArtError.PoolExhausted;
        const idx: u24 = @intCast(self.n48_used);
        self.n48_used += 1;
        self.n48_pool[idx] = .{
            .hdr = .{ .prefix = @splat(0), .prefix_len = 0, .num_children = 0 },
            .child_idx = @splat(0xFF),
            .children = @splat(NodeRef.NONE),
        };
        return .{ .kind = .node48, .index = idx };
    }

    fn allocNode256(self: *ArtIndex) ArtError!NodeRef {
        if (self.n256_used >= MAX_N256) return ArtError.PoolExhausted;
        const idx: u24 = @intCast(self.n256_used);
        self.n256_used += 1;
        self.n256_pool[idx] = .{
            .hdr = .{ .prefix = @splat(0), .prefix_len = 0, .num_children = 0 },
            .children = @splat(NodeRef.NONE),
        };
        return .{ .kind = .node256, .index = idx };
    }

    inline fn getHeader(self: *ArtIndex, ref: NodeRef) *Header {
        return switch (ref.kind) {
            .node4 => &self.n4_pool[ref.index].hdr,
            .node16 => &self.n16_pool[ref.index].hdr,
            .node48 => &self.n48_pool[ref.index].hdr,
            .node256 => &self.n256_pool[ref.index].hdr,
            else => unreachable,
        };
    }

    inline fn getHeaderConst(self: *const ArtIndex, ref: NodeRef) *const Header {
        return switch (ref.kind) {
            .node4 => &self.n4_pool[ref.index].hdr,
            .node16 => &self.n16_pool[ref.index].hdr,
            .node48 => &self.n48_pool[ref.index].hdr,
            .node256 => &self.n256_pool[ref.index].hdr,
            else => unreachable,
        };
    }

    /// SIMD-accelerated child lookup for Node16 using @Vector(16, u8).
    inline fn findChildNode16(n16: *const Node16, byte: u8) ?usize {
        const kvec: @Vector(16, u8) = n16.keys;
        const target: @Vector(16, u8) = @splat(byte);
        const eq_bits: u16 = @bitCast(kvec == target);
        const count: u5 = @intCast(n16.hdr.num_children);
        const valid_mask: u16 = if (count >= 16) 0xFFFF else (@as(u16, 1) << @as(u4, @intCast(count))) - 1;
        const hits = eq_bits & valid_mask;
        if (hits == 0) return null;
        return @ctz(hits);
    }

    fn findChildRef(self: *const ArtIndex, ref: NodeRef, byte: u8) NodeRef {
        return switch (ref.kind) {
            .node4 => blk: {
                const n = &self.n4_pool[ref.index];
                for (0..n.hdr.num_children) |i| {
                    if (n.keys[i] == byte) break :blk n.children[i];
                }
                break :blk NodeRef.NONE;
            },
            .node16 => blk: {
                const n = &self.n16_pool[ref.index];
                if (findChildNode16(n, byte)) |pos| break :blk n.children[pos];
                break :blk NodeRef.NONE;
            },
            .node48 => blk: {
                const n = &self.n48_pool[ref.index];
                const slot = n.child_idx[byte];
                if (slot != 0xFF) break :blk n.children[slot];
                break :blk NodeRef.NONE;
            },
            .node256 => self.n256_pool[ref.index].children[byte],
            else => NodeRef.NONE,
        };
    }

    fn findChildPtr(self: *ArtIndex, ref: NodeRef, byte: u8) ?*NodeRef {
        return switch (ref.kind) {
            .node4 => blk: {
                const n = &self.n4_pool[ref.index];
                for (0..n.hdr.num_children) |i| {
                    if (n.keys[i] == byte) break :blk &n.children[i];
                }
                break :blk null;
            },
            .node16 => blk: {
                const n = &self.n16_pool[ref.index];
                if (findChildNode16(n, byte)) |pos| break :blk &n.children[pos];
                break :blk null;
            },
            .node48 => blk: {
                const n = &self.n48_pool[ref.index];
                const slot = n.child_idx[byte];
                if (slot != 0xFF) break :blk &n.children[slot];
                break :blk null;
            },
            .node256 => blk: {
                const child = &self.n256_pool[ref.index].children[byte];
                break :blk if (child.isNone()) null else child;
            },
            else => null,
        };
    }

    /// Tail-recursive point lookup exercising Wasm 3.0 return_call.
    fn lookupTail(self: *const ArtIndex, cur: NodeRef, key: u64, key_bytes: [8]u8, depth: usize) ?u32 {
        if (cur.isNone()) return null;
        if (cur.kind == .leaf) {
            const lf = &self.leaves[cur.index];
            return if (lf.key == key) lf.row_id else null;
        }

        const hdr = self.getHeaderConst(cur);
        if (hdr.prefix_len > 0) {
            if (depth + hdr.prefix_len > 8) return null;
            for (0..hdr.prefix_len) |i| {
                if (hdr.prefix[i] != key_bytes[depth + i]) return null;
            }
        }
        const next_depth = depth + hdr.prefix_len;
        if (next_depth >= 8) return null;
        const child = self.findChildRef(cur, key_bytes[next_depth]);
        return @call(.always_tail, lookupTail, .{ self, child, key, key_bytes, next_depth + 1 });
    }

    pub fn lookup(self: *const ArtIndex, key: u64) ?u32 {
        return self.lookupTail(self.root, key, encodeKeyBytes(key), 0);
    }

    fn addChild(self: *ArtIndex, slot: *NodeRef, byte: u8, child: NodeRef) ArtError!void {
        switch (slot.kind) {
            .node4 => {
                const n = &self.n4_pool[slot.index];
                if (n.hdr.num_children < 4) {
                    var pos: usize = 0;
                    while (pos < n.hdr.num_children and n.keys[pos] < byte) : (pos += 1) {}
                    var j: usize = n.hdr.num_children;
                    while (j > pos) : (j -= 1) {
                        n.keys[j] = n.keys[j - 1];
                        n.children[j] = n.children[j - 1];
                    }
                    n.keys[pos] = byte;
                    n.children[pos] = child;
                    n.hdr.num_children += 1;
                    return;
                }
                // Promote Node4 -> Node16
                const new_ref = try self.allocNode16();
                const n16 = &self.n16_pool[new_ref.index];
                n16.hdr = n.hdr;
                for (0..4) |i| {
                    n16.keys[i] = n.keys[i];
                    n16.children[i] = n.children[i];
                }
                self.promotions += 1;
                slot.* = new_ref;
                try self.addChild(slot, byte, child);
            },
            .node16 => {
                const n = &self.n16_pool[slot.index];
                if (n.hdr.num_children < 16) {
                    var pos: usize = 0;
                    while (pos < n.hdr.num_children and n.keys[pos] < byte) : (pos += 1) {}
                    var j: usize = n.hdr.num_children;
                    while (j > pos) : (j -= 1) {
                        n.keys[j] = n.keys[j - 1];
                        n.children[j] = n.children[j - 1];
                    }
                    n.keys[pos] = byte;
                    n.children[pos] = child;
                    n.hdr.num_children += 1;
                    return;
                }
                // Promote Node16 -> Node48
                const new_ref = try self.allocNode48();
                const n48 = &self.n48_pool[new_ref.index];
                n48.hdr = n.hdr;
                for (0..16) |i| {
                    n48.child_idx[n.keys[i]] = @intCast(i);
                    n48.children[i] = n.children[i];
                }
                self.promotions += 1;
                slot.* = new_ref;
                try self.addChild(slot, byte, child);
            },
            .node48 => {
                const n = &self.n48_pool[slot.index];
                if (n.hdr.num_children < 48) {
                    var pos: usize = 0;
                    while (pos < 48 and !n.children[pos].isNone()) : (pos += 1) {}
                    n.children[pos] = child;
                    n.child_idx[byte] = @intCast(pos);
                    n.hdr.num_children += 1;
                    return;
                }
                // Promote Node48 -> Node256
                const new_ref = try self.allocNode256();
                const n256 = &self.n256_pool[new_ref.index];
                n256.hdr = n.hdr;
                for (0..256) |b| {
                    const idx = n.child_idx[b];
                    if (idx != 0xFF) {
                        n256.children[b] = n.children[idx];
                    }
                }
                self.promotions += 1;
                slot.* = new_ref;
                try self.addChild(slot, byte, child);
            },
            .node256 => {
                const n = &self.n256_pool[slot.index];
                n.children[byte] = child;
                n.hdr.num_children += 1;
            },
            else => unreachable,
        }
    }

    fn insertRec(self: *ArtIndex, slot: *NodeRef, key: u64, key_bytes: [8]u8, row_id: u32, depth: usize) ArtError!void {
        if (slot.isNone()) {
            slot.* = try self.allocLeaf(key, row_id);
            return;
        }

        if (slot.kind == .leaf) {
            const lf = &self.leaves[slot.index];
            if (lf.key == key) return ArtError.DuplicateKey;

            const old_leaf_ref = slot.*;
            const old_bytes = encodeKeyBytes(lf.key);
            var common: usize = 0;
            while (depth + common < 8 and old_bytes[depth + common] == key_bytes[depth + common]) {
                common += 1;
            }

            const new_n4 = try self.allocNode4();
            const n4 = &self.n4_pool[new_n4.index];
            n4.hdr.prefix_len = @intCast(common);
            for (0..common) |i| {
                n4.hdr.prefix[i] = key_bytes[depth + i];
            }

            const new_leaf_ref = try self.allocLeaf(key, row_id);
            slot.* = new_n4;
            try self.addChild(slot, old_bytes[depth + common], old_leaf_ref);
            try self.addChild(slot, key_bytes[depth + common], new_leaf_ref);
            return;
        }

        // Inner node: compare compressed prefix
        const hdr = self.getHeader(slot.*);
        var mismatch: usize = 0;
        while (mismatch < hdr.prefix_len and hdr.prefix[mismatch] == key_bytes[depth + mismatch]) {
            mismatch += 1;
        }

        if (mismatch < hdr.prefix_len) {
            // Split compressed prefix
            const old_ref = slot.*;
            const new_n4 = try self.allocNode4();
            const n4 = &self.n4_pool[new_n4.index];
            n4.hdr.prefix_len = @intCast(mismatch);
            for (0..mismatch) |i| {
                n4.hdr.prefix[i] = hdr.prefix[i];
            }

            const old_branch_byte = hdr.prefix[mismatch];
            const rem_len = hdr.prefix_len - @as(u8, @intCast(mismatch)) - 1;
            for (0..rem_len) |i| {
                hdr.prefix[i] = hdr.prefix[mismatch + 1 + i];
            }
            hdr.prefix_len = rem_len;

            const new_leaf_ref = try self.allocLeaf(key, row_id);
            slot.* = new_n4;
            try self.addChild(slot, old_branch_byte, old_ref);
            try self.addChild(slot, key_bytes[depth + mismatch], new_leaf_ref);
            return;
        }

        const next_depth = depth + hdr.prefix_len;
        const b = key_bytes[next_depth];
        if (self.findChildPtr(slot.*, b)) |child_ptr| {
            try self.insertRec(child_ptr, key, key_bytes, row_id, next_depth + 1);
        } else {
            const new_leaf = try self.allocLeaf(key, row_id);
            try self.addChild(slot, b, new_leaf);
        }
    }

    /// Insert a primary key -> row_id mapping. Fails with DuplicateKey if key exists.
    pub fn insert(self: *ArtIndex, key: u64, row_id: u32) ArtError!void {
        try self.insertRec(&self.root, key, encodeKeyBytes(key), row_id, 0);
        self.live_keys += 1;
    }

    fn removeChild(self: *ArtIndex, slot: *NodeRef, byte: u8) void {
        switch (slot.kind) {
            .node4 => {
                const n = &self.n4_pool[slot.index];
                var pos: usize = 0;
                while (pos < n.hdr.num_children and n.keys[pos] != byte) : (pos += 1) {}
                if (pos >= n.hdr.num_children) return;
                var j = pos;
                while (j + 1 < n.hdr.num_children) : (j += 1) {
                    n.keys[j] = n.keys[j + 1];
                    n.children[j] = n.children[j + 1];
                }
                n.hdr.num_children -= 1;
                n.children[n.hdr.num_children] = NodeRef.NONE;

                if (n.hdr.num_children == 1) {
                    const only_child = n.children[0];
                    const only_key = n.keys[0];
                    if (only_child.kind != .leaf) {
                        // Collapse prefix of n + only_key + child's prefix
                        const ch_hdr = self.getHeader(only_child);
                        var merged: [8]u8 = @splat(0);
                        var mlen: usize = 0;
                        for (0..n.hdr.prefix_len) |i| {
                            merged[mlen] = n.hdr.prefix[i];
                            mlen += 1;
                        }
                        merged[mlen] = only_key;
                        mlen += 1;
                        for (0..ch_hdr.prefix_len) |i| {
                            merged[mlen] = ch_hdr.prefix[i];
                            mlen += 1;
                        }
                        ch_hdr.prefix = merged;
                        ch_hdr.prefix_len = @intCast(mlen);
                    }
                    slot.* = only_child;
                    self.demotions += 1;
                } else if (n.hdr.num_children == 0) {
                    slot.* = NodeRef.NONE;
                }
            },
            .node16 => {
                const n = &self.n16_pool[slot.index];
                const pos = findChildNode16(n, byte) orelse return;
                var j = pos;
                while (j + 1 < n.hdr.num_children) : (j += 1) {
                    n.keys[j] = n.keys[j + 1];
                    n.children[j] = n.children[j + 1];
                }
                n.hdr.num_children -= 1;
                n.children[n.hdr.num_children] = NodeRef.NONE;

                // Shrink Node16 -> Node4 when <= 3 children remain
                if (n.hdr.num_children <= 3) {
                    if (self.allocNode4()) |new_ref| {
                        const n4 = &self.n4_pool[new_ref.index];
                        n4.hdr = n.hdr;
                        for (0..n.hdr.num_children) |i| {
                            n4.keys[i] = n.keys[i];
                            n4.children[i] = n.children[i];
                        }
                        slot.* = new_ref;
                        self.demotions += 1;
                    } else |_| {}
                }
            },
            .node48 => {
                const n = &self.n48_pool[slot.index];
                const idx = n.child_idx[byte];
                if (idx == 0xFF) return;
                n.child_idx[byte] = 0xFF;
                n.children[idx] = NodeRef.NONE;
                n.hdr.num_children -= 1;

                // Shrink Node48 -> Node16 when <= 12 children remain
                if (n.hdr.num_children <= 12) {
                    if (self.allocNode16()) |new_ref| {
                        const n16 = &self.n16_pool[new_ref.index];
                        n16.hdr = n.hdr;
                        n16.hdr.num_children = 0;
                        for (0..256) |b| {
                            const cidx = n.child_idx[b];
                            if (cidx != 0xFF) {
                                const k = n16.hdr.num_children;
                                n16.keys[k] = @intCast(b);
                                n16.children[k] = n.children[cidx];
                                n16.hdr.num_children += 1;
                            }
                        }
                        slot.* = new_ref;
                        self.demotions += 1;
                    } else |_| {}
                }
            },
            .node256 => {
                const n = &self.n256_pool[slot.index];
                if (n.children[byte].isNone()) return;
                n.children[byte] = NodeRef.NONE;
                n.hdr.num_children -= 1;

                // Shrink Node256 -> Node48 when <= 37 children remain
                if (n.hdr.num_children <= 37) {
                    if (self.allocNode48()) |new_ref| {
                        const n48 = &self.n48_pool[new_ref.index];
                        n48.hdr = n.hdr;
                        n48.hdr.num_children = 0;
                        for (0..256) |b| {
                            if (!n.children[b].isNone()) {
                                const k: u8 = @intCast(n48.hdr.num_children);
                                n48.child_idx[b] = k;
                                n48.children[k] = n.children[b];
                                n48.hdr.num_children += 1;
                            }
                        }
                        slot.* = new_ref;
                        self.demotions += 1;
                    } else |_| {}
                }
            },
            else => {},
        }
    }

    fn deleteRec(self: *ArtIndex, slot: *NodeRef, key: u64, key_bytes: [8]u8, depth: usize) ?u32 {
        if (slot.isNone()) return null;
        if (slot.kind == .leaf) {
            const lf = &self.leaves[slot.index];
            if (lf.key == key) {
                const old_row = lf.row_id;
                slot.* = NodeRef.NONE;
                return old_row;
            }
            return null;
        }

        const hdr = self.getHeader(slot.*);
        if (depth + hdr.prefix_len > 8) return null;
        for (0..hdr.prefix_len) |i| {
            if (hdr.prefix[i] != key_bytes[depth + i]) return null;
        }

        const next_depth = depth + hdr.prefix_len;
        if (next_depth >= 8) return null;
        const b = key_bytes[next_depth];
        const child_ptr = self.findChildPtr(slot.*, b) orelse return null;

        if (child_ptr.kind == .leaf) {
            const lf = &self.leaves[child_ptr.index];
            if (lf.key != key) return null;
            const old_row = lf.row_id;
            self.removeChild(slot, b);
            return old_row;
        }

        const res = self.deleteRec(child_ptr, key, key_bytes, next_depth + 1);
        if (res != null and child_ptr.isNone()) {
            self.removeChild(slot, b);
        }
        return res;
    }

    pub fn delete(self: *ArtIndex, key: u64) ?u32 {
        const res = self.deleteRec(&self.root, key, encodeKeyBytes(key), 0);
        if (res != null) self.live_keys -= 1;
        return res;
    }

    fn rangeScanRec(
        self: *const ArtIndex,
        cur: NodeRef,
        lo: u64,
        hi: u64,
        out_keys: []u64,
        out_rows: []u32,
        count: *usize,
    ) void {
        if (cur.isNone() or count.* >= out_rows.len) return;
        if (cur.kind == .leaf) {
            const lf = &self.leaves[cur.index];
            if (lf.key >= lo and lf.key <= hi) {
                out_keys[count.*] = lf.key;
                out_rows[count.*] = lf.row_id;
                count.* += 1;
            }
            return;
        }

        switch (cur.kind) {
            .node4 => {
                const n = &self.n4_pool[cur.index];
                for (0..n.hdr.num_children) |i| {
                    self.rangeScanRec(n.children[i], lo, hi, out_keys, out_rows, count);
                }
            },
            .node16 => {
                const n = &self.n16_pool[cur.index];
                for (0..n.hdr.num_children) |i| {
                    self.rangeScanRec(n.children[i], lo, hi, out_keys, out_rows, count);
                }
            },
            .node48 => {
                const n = &self.n48_pool[cur.index];
                for (0..256) |b| {
                    const idx = n.child_idx[b];
                    if (idx != 0xFF) {
                        self.rangeScanRec(n.children[idx], lo, hi, out_keys, out_rows, count);
                    }
                }
            },
            .node256 => {
                const n = &self.n256_pool[cur.index];
                for (0..256) |b| {
                    if (!n.children[b].isNone()) {
                        self.rangeScanRec(n.children[b], lo, hi, out_keys, out_rows, count);
                    }
                }
            },
            else => {},
        }
    }

    /// Lexicographic range scan returning all (key, row_id) pairs in [lo, hi] in sorted key order.
    pub fn rangeScan(self: *const ArtIndex, lo: u64, hi: u64, out_keys: []u64, out_rows: []u32) usize {
        var count: usize = 0;
        self.rangeScanRec(self.root, lo, hi, out_keys, out_rows, &count);
        return count;
    }
};
