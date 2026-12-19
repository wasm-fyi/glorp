const std = @import("std");

pub const Q4_GROUP_SIZE: usize = 32;

/// Deterministic SplitMix64 PRNG for repeatable weight synthesis & sampling.
pub const Rng = struct {
    state: u64,

    pub fn init(seed: u64) Rng {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextF32Unit(self: *Rng) f32 {
        // Uniform in [0, 1)
        const bits: u32 = @intCast(self.nextU64() >> 40);
        return @as(f32, @floatFromInt(bits)) * (1.0 / 16777216.0);
    }

    pub fn nextSymmetricSigned(self: *Rng) f32 {
        // Approximate zero-mean triangular distribution in [-1, 1]
        return self.nextF32Unit() - self.nextF32Unit();
    }
};

/// Per-row symmetric INT8 quantized matrix (GGUF-style Q8 per-channel).
pub const Q8Matrix = struct {
    rows: usize,
    cols: usize,
    data: []i8,
    scales: []f32,

    pub fn initRandom(alloc: std.mem.Allocator, rows: usize, cols: usize, rng: *Rng, std_scale: f32) !Q8Matrix {
        const data = try alloc.alloc(i8, rows * cols);
        const scales = try alloc.alloc(f32, rows);
        const inv_sqrt_in = std_scale / @sqrt(@as(f32, @floatFromInt(cols)));

        for (0..rows) |r| {
            // Row scale varies slightly per channel to exercise per-row rescaling
            const row_scale = inv_sqrt_in * (0.85 + 0.30 * rng.nextF32Unit()) / 127.0;
            scales[r] = row_scale;
            const row_off = r * cols;
            var c: usize = 0;
            while (c < cols) : (c += 1) {
                const s = rng.nextSymmetricSigned();
                const q_f = std.math.clamp(s * 120.0, -127.0, 127.0);
                data[row_off + c] = @intFromFloat(@round(q_f));
            }
        }
        return .{ .rows = rows, .cols = cols, .data = data, .scales = scales };
    }

    /// Quantize activation vector x[cols] into INT8 + scale and compute Q8xQ8 SIMD matvec.
    pub fn matvec(self: *const Q8Matrix, x: []const f32, out: []f32, x_q_scratch: []i8) void {
        const cols = self.cols;
        // 1. Dynamic absmax activation quantization (SIMD128)
        var vmax: @Vector(4, f32) = @splat(0.0);
        var i: usize = 0;
        while (i + 4 <= cols) : (i += 4) {
            const vx: @Vector(4, f32) = x[i..][0..4].*;
            vmax = @max(vmax, @abs(vx));
        }
        var absmax = @max(@max(vmax[0], vmax[1]), @max(vmax[2], vmax[3]));
        while (i < cols) : (i += 1) {
            absmax = @max(absmax, @abs(x[i]));
        }
        if (absmax < 1e-8) {
            @memset(out[0..self.rows], 0.0);
            return;
        }

        const x_scale = absmax / 127.0;
        const inv_x_scale = 127.0 / absmax;
        for (0..cols) |c| {
            const q = std.math.clamp(@round(x[c] * inv_x_scale), -127.0, 127.0);
            x_q_scratch[c] = @intFromFloat(q);
        }

        // 2. Integer SIMD128 dot product per row (16 x i8 -> 8 x i16 -> 4 x i32)
        for (0..self.rows) |r| {
            const w_row = self.data[r * cols ..][0..cols];
            var acc: @Vector(4, i32) = @splat(0);
            var k: usize = 0;
            while (k + 16 <= cols) : (k += 16) {
                const vw: @Vector(16, i8) = w_row[k..][0..16].*;
                const vx: @Vector(16, i8) = x_q_scratch[k..][0..16].*;
                // Widen 16xi8 to four 4xi32 chunks for guaranteed overflow-free accumulation
                inline for (0..4) |chunk| {
                    const base = chunk * 4;
                    const w4: @Vector(4, i32) = .{
                        vw[base + 0], vw[base + 1], vw[base + 2], vw[base + 3],
                    };
                    const x4: @Vector(4, i32) = .{
                        vx[base + 0], vx[base + 1], vx[base + 2], vx[base + 3],
                    };
                    acc += w4 * x4;
                }
            }
            var sum: i32 = acc[0] + acc[1] + acc[2] + acc[3];
            while (k < cols) : (k += 1) {
                sum += @as(i32, w_row[k]) * @as(i32, x_q_scratch[k]);
            }
            out[r] = @as(f32, @floatFromInt(sum)) * (self.scales[r] * x_scale);
        }
    }
};

/// Group-32 INT4 quantized matrix (Q4_0 layout: 16 packed bytes + 1 f32 scale per 32 weights).
pub const Q4Matrix = struct {
    rows: usize,
    cols: usize,
    groups_per_row: usize,
    /// Packed 4-bit nibbles: low nibble = even weight + 8, high nibble = odd weight + 8
    packed_nibbles: []u8,
    group_scales: []f32,

    pub fn initRandom(alloc: std.mem.Allocator, rows: usize, cols: usize, rng: *Rng, std_scale: f32) !Q4Matrix {
        std.debug.assert(cols % Q4_GROUP_SIZE == 0);
        const gpr = cols / Q4_GROUP_SIZE;
        const packed_nibbles = try alloc.alloc(u8, rows * gpr * (Q4_GROUP_SIZE / 2));
        const group_scales = try alloc.alloc(f32, rows * gpr);
        const base_scale = (std_scale / @sqrt(@as(f32, @floatFromInt(cols)))) / 7.0;

        for (0..rows) |r| {
            for (0..gpr) |g| {
                const g_idx = r * gpr + g;
                group_scales[g_idx] = base_scale * (0.80 + 0.40 * rng.nextF32Unit());
                const byte_off = g_idx * (Q4_GROUP_SIZE / 2);
                for (0..(Q4_GROUP_SIZE / 2)) |b| {
                    const q0: i32 = @intFromFloat(@round(std.math.clamp(rng.nextSymmetricSigned() * 7.0, -8.0, 7.0)));
                    const q1: i32 = @intFromFloat(@round(std.math.clamp(rng.nextSymmetricSigned() * 7.0, -8.0, 7.0)));
                    const n0: u8 = @intCast(q0 + 8);
                    const n1: u8 = @intCast(q1 + 8);
                    packed_nibbles[byte_off + b] = (n0 & 0x0F) | ((n1 & 0x0F) << 4);
                }
            }
        }
        return .{
            .rows = rows,
            .cols = cols,
            .groups_per_row = gpr,
            .packed_nibbles = packed_nibbles,
            .group_scales = group_scales,
        };
    }

    /// Group-dequantized Q4_0 x FP32 SIMD128 matvec.
    pub fn matvec(self: *const Q4Matrix, x: []const f32, out: []f32) void {
        const gpr = self.groups_per_row;
        const half = Q4_GROUP_SIZE / 2;

        for (0..self.rows) |r| {
            var row_sum: f32 = 0.0;
            const g_base = r * gpr;
            for (0..gpr) |g| {
                const g_idx = g_base + g;
                const scale = self.group_scales[g_idx];
                const bytes = self.packed_nibbles[g_idx * half ..][0..half];
                const x_grp = x[g * Q4_GROUP_SIZE ..][0..Q4_GROUP_SIZE];

                var acc: @Vector(4, f32) = @splat(0.0);
                var b: usize = 0;
                while (b < half) : (b += 2) {
                    const p0 = bytes[b];
                    const p1 = bytes[b + 1];
                    const w4: @Vector(4, f32) = .{
                        @floatFromInt(@as(i32, p0 & 0x0F) - 8),
                        @floatFromInt(@as(i32, p0 >> 4) - 8),
                        @floatFromInt(@as(i32, p1 & 0x0F) - 8),
                        @floatFromInt(@as(i32, p1 >> 4) - 8),
                    };
                    const x4: @Vector(4, f32) = x_grp[b * 2 ..][0..4].*;
                    acc += w4 * x4;
                }
                row_sum += (acc[0] + acc[1] + acc[2] + acc[3]) * scale;
            }
            out[r] = row_sum;
        }
    }
};
