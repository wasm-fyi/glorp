const std = @import("std");
const hlc = @import("hlc.zig");

pub const Bias = enum {
    add_wins,
    remove_wins,
};

pub const Map = std.AutoHashMapUnmanaged(u64, hlc.HlcTimestamp);

pub const LwwElementSet = struct {
    add_map: Map,
    remove_map: Map,
    bias: Bias,

    pub fn init(bias: Bias) LwwElementSet {
        return .{
            .add_map = .{},
            .remove_map = .{},
            .bias = bias,
        };
    }

    pub fn deinit(self: *LwwElementSet, alloc: std.mem.Allocator) void {
        self.add_map.deinit(alloc);
        self.remove_map.deinit(alloc);
    }

    pub fn add(self: *LwwElementSet, alloc: std.mem.Allocator, key: u64, ts: hlc.HlcTimestamp) !void {
        const gop = try self.add_map.getOrPut(alloc, key);
        if (!gop.found_existing or ts > gop.value_ptr.*) {
            gop.value_ptr.* = ts;
        }
    }

    pub fn remove(self: *LwwElementSet, alloc: std.mem.Allocator, key: u64, ts: hlc.HlcTimestamp) !void {
        const gop = try self.remove_map.getOrPut(alloc, key);
        if (!gop.found_existing or ts > gop.value_ptr.*) {
            gop.value_ptr.* = ts;
        }
    }

    pub fn contains(self: *const LwwElementSet, key: u64) bool {
        const t_add = self.add_map.get(key) orelse return false;
        const t_rem = self.remove_map.get(key) orelse return true;
        if (t_add > t_rem) return true;
        if (t_add < t_rem) return false;
        return self.bias == .add_wins;
    }

    pub fn merge(self: *LwwElementSet, alloc: std.mem.Allocator, other: *const LwwElementSet) !void {
        var add_it = other.add_map.iterator();
        while (add_it.next()) |entry| {
            try self.add(alloc, entry.key_ptr.*, entry.value_ptr.*);
        }
        var rem_it = other.remove_map.iterator();
        while (rem_it.next()) |entry| {
            try self.remove(alloc, entry.key_ptr.*, entry.value_ptr.*);
        }
    }

    pub fn clone(self: *const LwwElementSet, alloc: std.mem.Allocator) !LwwElementSet {
        var out = LwwElementSet.init(self.bias);
        try out.merge(alloc, self);
        return out;
    }

    pub fn activeCount(self: *const LwwElementSet) u32 {
        var count: u32 = 0;
        var it = self.add_map.iterator();
        while (it.next()) |entry| {
            if (self.contains(entry.key_ptr.*)) count += 1;
        }
        return count;
    }

    pub fn canonicalDigest(self: *const LwwElementSet, alloc: std.mem.Allocator) !u64 {
        const Pair = struct {
            key: u64,
            val: u64,
            fn lessThan(_: void, a: @This(), b: @This()) bool {
                return a.key < b.key;
            }
        };

        var add_pairs = try alloc.alloc(Pair, self.add_map.count());
        defer alloc.free(add_pairs);
        var idx: usize = 0;
        var ait = self.add_map.iterator();
        while (ait.next()) |e| {
            add_pairs[idx] = .{ .key = e.key_ptr.*, .val = e.value_ptr.* };
            idx += 1;
        }
        std.sort.block(Pair, add_pairs, {}, Pair.lessThan);

        var rem_pairs = try alloc.alloc(Pair, self.remove_map.count());
        defer alloc.free(rem_pairs);
        idx = 0;
        var rit = self.remove_map.iterator();
        while (rit.next()) |e| {
            rem_pairs[idx] = .{ .key = e.key_ptr.*, .val = e.value_ptr.* };
            idx += 1;
        }
        std.sort.block(Pair, rem_pairs, {}, Pair.lessThan);

        var hasher = std.hash.Fnv1a_64.init();
        for (add_pairs) |p| {
            hasher.update(std.mem.asBytes(&p.key));
            hasher.update(std.mem.asBytes(&p.val));
            const alive: u8 = if (self.contains(p.key)) 1 else 0;
            hasher.update(&[_]u8{alive});
        }
        hasher.update(&[_]u8{0xFF});
        for (rem_pairs) |p| {
            hasher.update(std.mem.asBytes(&p.key));
            hasher.update(std.mem.asBytes(&p.val));
        }
        return hasher.final();
    }
};
