const std = @import("std");

pub const AuditReport = struct {
    histogram: [16]u32,
    overflow_bits: usize,
    nonzero_buckets: usize,
};

pub const CountingBloom4Bit = struct {
    nibbles: []u8,
    overflow: std.DynamicBitSetUnmanaged,
    num_buckets: usize,
    num_hashes: u32,
    insert_count: u64,
    delete_count: u64,
    saturation_events: u64,

    pub fn init(alloc: std.mem.Allocator, num_buckets: usize, num_hashes: u32) !CountingBloom4Bit {
        const byte_len = (num_buckets + 1) / 2;
        const nibbles = try alloc.alloc(u8, byte_len);
        @memset(nibbles, 0);
        const overflow = try std.DynamicBitSetUnmanaged.initEmpty(alloc, num_buckets);
        return .{
            .nibbles = nibbles,
            .overflow = overflow,
            .num_buckets = num_buckets,
            .num_hashes = num_hashes,
            .insert_count = 0,
            .delete_count = 0,
            .saturation_events = 0,
        };
    }

    inline fn getNibble(self: *const CountingBloom4Bit, idx: usize) u4 {
        const b = self.nibbles[idx >> 1];
        if ((idx & 1) == 0) {
            return @truncate(b & 0x0F);
        }
        return @truncate(b >> 4);
    }

    inline fn setNibble(self: *CountingBloom4Bit, idx: usize, val: u4) void {
        const byte_idx = idx >> 1;
        const b = self.nibbles[byte_idx];
        if ((idx & 1) == 0) {
            self.nibbles[byte_idx] = (b & 0xF0) | @as(u8, val);
        } else {
            self.nibbles[byte_idx] = (b & 0x0F) | (@as(u8, val) << 4);
        }
    }

    inline fn hashPair(key: u64) struct { h1: u64, h2: u64 } {
        const bytes = std.mem.asBytes(&key);
        const h1 = std.hash.Wyhash.hash(0x9E37_79B9_7F4A_7C15, bytes);
        const h2 = std.hash.Wyhash.hash(0xBF58_476D_1CE4_E5B9, bytes) | 1;
        return .{ .h1 = h1, .h2 = h2 };
    }

    inline fn bucketAt(self: *const CountingBloom4Bit, h1: u64, h2: u64, i: u32) usize {
        const combined = h1 +% (@as(u64, i) *% h2);
        return @intCast(combined % @as(u64, self.num_buckets));
    }

    pub fn insert(self: *CountingBloom4Bit, key: u64) void {
        const hp = hashPair(key);
        var i: u32 = 0;
        while (i < self.num_hashes) : (i += 1) {
            const idx = self.bucketAt(hp.h1, hp.h2, i);
            const cur = self.getNibble(idx);
            if (cur < 15) {
                self.setNibble(idx, cur + 1);
            } else {
                self.overflow.set(idx);
                self.saturation_events += 1;
            }
        }
        self.insert_count += 1;
    }

    pub fn contains(self: *const CountingBloom4Bit, key: u64) bool {
        const hp = hashPair(key);
        var i: u32 = 0;
        while (i < self.num_hashes) : (i += 1) {
            const idx = self.bucketAt(hp.h1, hp.h2, i);
            if (self.getNibble(idx) == 0) return false;
        }
        return true;
    }

    pub fn remove(self: *CountingBloom4Bit, key: u64) bool {
        if (!self.contains(key)) return false;
        const hp = hashPair(key);
        var i: u32 = 0;
        while (i < self.num_hashes) : (i += 1) {
            const idx = self.bucketAt(hp.h1, hp.h2, i);
            if (!self.overflow.isSet(idx)) {
                const cur = self.getNibble(idx);
                if (cur > 0) {
                    self.setNibble(idx, cur - 1);
                }
            }
        }
        self.delete_count += 1;
        return true;
    }

    pub fn audit(self: *const CountingBloom4Bit) AuditReport {
        var hist: [16]u32 = @splat(0);
        var nonzero: usize = 0;
        var idx: usize = 0;
        while (idx < self.num_buckets) : (idx += 1) {
            const v = self.getNibble(idx);
            hist[v] += 1;
            if (v > 0) nonzero += 1;
        }
        return .{
            .histogram = hist,
            .overflow_bits = self.overflow.count(),
            .nonzero_buckets = nonzero,
        };
    }
};
