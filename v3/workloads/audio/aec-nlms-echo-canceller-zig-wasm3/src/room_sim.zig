const std = @import("std");

pub const Vec4 = @Vector(4, f32);
pub const RIR_TAPS: usize = 2048;

/// Simulates a physical speaker-to-microphone acoustic room impulse response
/// (direct propagation delay, early wall reflections, and exponential diffuse tail).
pub const RoomEchoPath = struct {
    rir: [RIR_TAPS]f32 align(16),
    /// Doubled history buffer so SIMD 4-wide loads remain contiguous without wrapping.
    hist: [RIR_TAPS * 2]f32 align(16),
    head: usize,

    pub fn init(seed: u64) RoomEchoPath {
        var self: RoomEchoPath = undefined;
        @memset(&self.rir, 0.0);
        @memset(&self.hist, 0.0);
        self.head = 0;

        // Direct path at tap 42 (~2.6 ms at 16 kHz)
        self.rir[42] = 0.52;
        self.rir[43] = -0.14;
        // Early specular reflections
        const early_taps = [_]struct { idx: usize, amp: f32 }{
            .{ .idx = 115, .amp = 0.31 },
            .{ .idx = 203, .amp = -0.24 },
            .{ .idx = 347, .amp = 0.19 },
            .{ .idx = 512, .amp = -0.14 },
            .{ .idx = 789, .amp = 0.10 },
            .{ .idx = 1091, .amp = -0.075 },
        };
        for (early_taps) |e| {
            self.rir[e.idx] = e.amp;
        }

        // Diffuse reverberant tail with deterministic PRNG and exponential decay
        var rng = seed;
        for (44..RIR_TAPS) |k| {
            rng +%= 0x9e3779b97f4a7c15;
            var z = rng;
            z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
            z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
            z = z ^ (z >> 31);
            const u = (@as(f32, @floatFromInt(@as(u32, @truncate(z >> 40)))) / 16777216.0) * 2.0 - 1.0;
            const decay = std.math.exp(-@as(f32, @floatFromInt(k - 42)) / 360.0);
            self.rir[k] += u * decay * 0.032;
        }
        return self;
    }

    /// Filters a single far-end sample through the 2048-tap room impulse response using SIMD128.
    pub fn step(self: *RoomEchoPath, far_sample: f32) f32 {
        self.head = (self.head + RIR_TAPS - 1) & (RIR_TAPS - 1);
        self.hist[self.head] = far_sample;
        self.hist[self.head + RIR_TAPS] = far_sample;

        var acc0: Vec4 = @splat(0.0);
        var acc1: Vec4 = @splat(0.0);
        var acc2: Vec4 = @splat(0.0);
        var acc3: Vec4 = @splat(0.0);

        const h_ptr: [*]const f32 = @ptrCast(&self.hist[self.head]);
        const r_ptr: [*]const f32 = @ptrCast(&self.rir[0]);

        var k: usize = 0;
        while (k < RIR_TAPS) : (k += 16) {
            const x0: Vec4 = h_ptr[k..][0..4].*;
            const w0: Vec4 = r_ptr[k..][0..4].*;
            acc0 += x0 * w0;

            const x1: Vec4 = h_ptr[k + 4 ..][0..4].*;
            const w1: Vec4 = r_ptr[k + 4 ..][0..4].*;
            acc1 += x1 * w1;

            const x2: Vec4 = h_ptr[k + 8 ..][0..4].*;
            const w2: Vec4 = r_ptr[k + 8 ..][0..4].*;
            acc2 += x2 * w2;

            const x3: Vec4 = h_ptr[k + 12 ..][0..4].*;
            const w3: Vec4 = r_ptr[k + 12 ..][0..4].*;
            acc3 += x3 * w3;
        }

        const sum = (acc0 + acc1) + (acc2 + acc3);
        return @reduce(.Add, sum);
    }
};
