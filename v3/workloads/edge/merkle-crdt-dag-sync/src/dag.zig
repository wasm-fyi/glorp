const std = @import("std");

pub const Cid = [32]u8;
pub const MAX_PARENTS = 4;

pub const OpKind = enum(u8) {
    kv_put = 1,
    kv_del = 2,
    counter_add = 3,
    set_add = 4,
    set_remove = 5,
    merge_nop = 6,
};

pub const DagNode = struct {
    cid: Cid,
    parents: [MAX_PARENTS]Cid,
    parent_count: u8,
    replica_id: u16,
    op_kind: OpKind,
    lamport: u64,
    key_id: u32,
    value: i64,
    seq: u32,
};

pub fn cidLess(a: Cid, b: Cid) bool {
    for (0..32) |i| {
        if (a[i] != b[i]) return a[i] < b[i];
    }
    return false;
}

pub fn cidEqual(a: Cid, b: Cid) bool {
    return std.mem.eql(u8, &a, &b);
}

pub fn computeCid(
    parents: []const Cid,
    replica_id: u16,
    op_kind: OpKind,
    lamport: u64,
    key_id: u32,
    value: i64,
    seq: u32,
) Cid {
    var hasher = std.crypto.hash.Blake3.init(.{});
    var hdr: [24]u8 = undefined;
    hdr[0] = @intCast(parents.len);
    hdr[1] = @intFromEnum(op_kind);
    std.mem.writeInt(u16, hdr[2..4], replica_id, .little);
    std.mem.writeInt(u32, hdr[4..8], key_id, .little);
    std.mem.writeInt(u64, hdr[8..16], lamport, .little);
    std.mem.writeInt(i64, hdr[16..24], value, .little);
    hasher.update(&hdr);

    var seq_buf: [4]u8 = undefined;
    std.mem.writeInt(u32, &seq_buf, seq, .little);
    hasher.update(&seq_buf);

    for (parents) |p| {
        hasher.update(&p);
    }
    var out: Cid = undefined;
    hasher.final(&out);
    return out;
}

pub const BlockStore = struct {
    alloc: std.mem.Allocator,
    nodes: std.ArrayList(DagNode),
    // Open-addressing hash table mapping Cid -> index+1 (0 = empty)
    buckets: []u32,
    heads: std.ArrayList(u32),

    pub fn init(alloc: std.mem.Allocator, table_pow2: usize) !BlockStore {
        const cap = @as(usize, 1) << @intCast(table_pow2);
        const buckets = try alloc.alloc(u32, cap);
        @memset(buckets, 0);
        return .{
            .alloc = alloc,
            .nodes = std.ArrayList(DagNode).empty,
            .buckets = buckets,
            .heads = std.ArrayList(u32).empty,
        };
    }

    fn slotIndex(self: *const BlockStore, cid: Cid) usize {
        const h = std.mem.readInt(u64, cid[0..8], .little);
        return @intCast(h & (self.buckets.len - 1));
    }

    pub fn find(self: *const BlockStore, cid: Cid) ?u32 {
        const mask = self.buckets.len - 1;
        var pos = self.slotIndex(cid);
        var probes: usize = 0;
        while (probes < self.buckets.len) : (probes += 1) {
            const entry = self.buckets[pos];
            if (entry == 0) return null;
            const idx = entry - 1;
            if (cidEqual(self.nodes.items[idx].cid, cid)) return idx;
            pos = (pos + 1) & mask;
        }
        return null;
    }

    pub fn contains(self: *const BlockStore, cid: Cid) bool {
        return self.find(cid) != null;
    }

    pub fn verifyNodeCid(node: *const DagNode) bool {
        const expected = computeCid(
            node.parents[0..node.parent_count],
            node.replica_id,
            node.op_kind,
            node.lamport,
            node.key_id,
            node.value,
            node.seq,
        );
        return cidEqual(expected, node.cid);
    }

    pub fn put(self: *BlockStore, node: DagNode) !u32 {
        if (self.find(node.cid)) |existing| {
            return existing;
        }
        if (!verifyNodeCid(&node)) return error.InvalidMerkleCid;

        const idx: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.alloc, node);

        const mask = self.buckets.len - 1;
        var pos = self.slotIndex(node.cid);
        while (self.buckets[pos] != 0) {
            pos = (pos + 1) & mask;
        }
        self.buckets[pos] = idx + 1;

        // Update frontier heads: remove any parent currently in heads, then add idx
        for (node.parents[0..node.parent_count]) |pcid| {
            if (self.find(pcid)) |pidx| {
                self.removeHead(pidx);
            }
        }
        try self.heads.append(self.alloc, idx);
        return idx;
    }

    fn removeHead(self: *BlockStore, target_idx: u32) void {
        var i: usize = 0;
        while (i < self.heads.items.len) {
            if (self.heads.items[i] == target_idx) {
                _ = self.heads.swapRemove(i);
            } else {
                i += 1;
            }
        }
    }

    pub fn headCids(self: *const BlockStore, alloc: std.mem.Allocator) ![]Cid {
        const out = try alloc.alloc(Cid, self.heads.items.len);
        for (self.heads.items, 0..) |idx, i| {
            out[i] = self.nodes.items[idx].cid;
        }
        std.sort.pdq(Cid, out, {}, struct {
            fn lt(_: void, a: Cid, b: Cid) bool {
                return cidLess(a, b);
            }
        }.lt);
        return out;
    }

    pub fn maxLamport(self: *const BlockStore) u64 {
        var m: u64 = 0;
        for (self.heads.items) |hidx| {
            const l = self.nodes.items[hidx].lamport;
            if (l > m) m = l;
        }
        return m;
    }
};
