const std = @import("std");
const Wyhash = std.hash.Wyhash;

pub const ROWS: usize = 4;
pub const WIDTH: usize = 1024;
pub const WIDTH_MASK: usize = WIDTH - 1;
pub const TOP_K: usize = 32;

const ROW_SEEDS = [ROWS]u64{
    0x9E37_79B9_7F4A_7C15,
    0xBF58_476D_1CE4_E5B9,
    0x94D0_49BB_1331_11EB,
    0xD6E8_FEB8_6659_FD93,
};

pub const HeavyHitter = struct {
    key: u64,
    est: u32,
};

fn compareMinHeap(_: void, a: HeavyHitter, b: HeavyHitter) std.math.Order {
    const ord = std.math.order(a.est, b.est);
    if (ord != .eq) return ord;
    return std.math.order(a.key, b.key);
}

pub const MinHeap = std.PriorityQueue(HeavyHitter, void, compareMinHeap);

pub const CountMinHeavyHitters = struct {
    table: [ROWS][WIDTH]u32,
    pq: MinHeap,
    total_weight: u64,

    pub fn init(alloc: std.mem.Allocator) !CountMinHeavyHitters {
        var self = CountMinHeavyHitters{
            .table = @splat(@splat(0)),
            .pq = MinHeap.empty,
            .total_weight = 0,
        };
        try self.pq.ensureTotalCapacity(alloc, TOP_K);
        return self;
    }

    inline fn rowCol(row: usize, key: u64) usize {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, key, .little);
        return @as(usize, @truncate(Wyhash.hash(ROW_SEEDS[row], &buf))) & WIDTH_MASK;
    }

    pub fn query(self: *const CountMinHeavyHitters, key: u64) u32 {
        var min_val: u32 = std.math.maxInt(u32);
        inline for (0..ROWS) |r| {
            const col = rowCol(r, key);
            const v = self.table[r][col];
            if (v < min_val) min_val = v;
        }
        return min_val;
    }

    /// Conservative update: only raise counters up to min_est + weight.
    pub fn update(self: *CountMinHeavyHitters, alloc: std.mem.Allocator, key: u64, weight: u32) !void {
        var cols: [ROWS]usize = undefined;
        var min_val: u32 = std.math.maxInt(u32);
        inline for (0..ROWS) |r| {
            const col = rowCol(r, key);
            cols[r] = col;
            const v = self.table[r][col];
            if (v < min_val) min_val = v;
        }

        const new_est = min_val +| weight;
        inline for (0..ROWS) |r| {
            if (self.table[r][cols[r]] < new_est) {
                self.table[r][cols[r]] = new_est;
            }
        }
        self.total_weight += weight;

        // Maintain bounded top-K min-heap
        for (self.pq.items, 0..) |item, idx| {
            if (item.key == key) {
                _ = self.pq.popIndex(idx);
                try self.pq.push(alloc, .{ .key = key, .est = new_est });
                return;
            }
        }

        if (self.pq.count() < TOP_K) {
            try self.pq.push(alloc, .{ .key = key, .est = new_est });
        } else if (self.pq.peek()) |min_item| {
            if (new_est > min_item.est) {
                _ = self.pq.pop();
                try self.pq.push(alloc, .{ .key = key, .est = new_est });
            }
        }
    }
};
