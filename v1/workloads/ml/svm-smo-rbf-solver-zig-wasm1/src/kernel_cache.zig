const std = @import("std");
const dataset = @import("dataset.zig");

pub const CACHE_SLOTS: usize = 32;

const Slot = struct {
    sample_idx: i32 = -1,
    stamp: u64 = 0,
    row: [dataset.N_TRAIN]f32 align(16) = undefined,
};

/// LRU Kernel Row Cache computing RBF kernel values K(x_i, x_j) = exp(-gamma * ||x_i - x_j||^2)
/// using SIMD128 4-wide vector arithmetic.
pub const KernelCache = struct {
    slots: [CACHE_SLOTS]Slot,
    x_data: *const [dataset.N_TRAIN]dataset.Vec16,
    gamma: f32,
    clock: u64,
    hits: u64,
    misses: u64,

    pub fn initInPlace(
        self: *KernelCache,
        x_data: *const [dataset.N_TRAIN]dataset.Vec16,
        gamma: f32,
    ) void {
        self.x_data = x_data;
        self.gamma = gamma;
        self.clock = 0;
        self.hits = 0;
        self.misses = 0;
        for (&self.slots) |*s| {
            s.sample_idx = -1;
            s.stamp = 0;
        }
    }

    pub fn getRow(self: *KernelCache, i: usize) *const [dataset.N_TRAIN]f32 {
        self.clock += 1;
        const target: i32 = @intCast(i);
        var lru_slot: usize = 0;
        var min_stamp: u64 = std.math.maxInt(u64);

        for (&self.slots, 0..) |*slot, idx| {
            if (slot.sample_idx == target) {
                slot.stamp = self.clock;
                self.hits += 1;
                return &slot.row;
            }
            if (slot.sample_idx < 0) {
                lru_slot = idx;
                min_stamp = 0;
                break;
            }
            if (slot.stamp < min_stamp) {
                min_stamp = slot.stamp;
                lru_slot = idx;
            }
        }

        self.misses += 1;
        const slot = &self.slots[lru_slot];
        slot.sample_idx = target;
        slot.stamp = self.clock;

        const xi = &self.x_data[i];
        const neg_gamma = -self.gamma;
        for (0..dataset.N_TRAIN) |j| {
            if (i == j) {
                slot.row[j] = 1.0;
            } else {
                const d2 = sqDistSimd(xi, &self.x_data[j]);
                slot.row[j] = @exp(neg_gamma * d2);
            }
        }
        return &slot.row;
    }
};

pub inline fn sqDistSimd(a: *const dataset.Vec16, b: *const dataset.Vec16) f32 {
    var acc: @Vector(4, f32) = @splat(0.0);
    inline for (0..4) |chunk| {
        const off = chunk * 4;
        const va = @Vector(4, f32){ a[off], a[off + 1], a[off + 2], a[off + 3] };
        const vb = @Vector(4, f32){ b[off], b[off + 1], b[off + 2], b[off + 3] };
        const diff = va - vb;
        acc += diff * diff;
    }
    return acc[0] + acc[1] + acc[2] + acc[3];
}
