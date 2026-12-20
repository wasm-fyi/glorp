//! Dense row-major N-way tensor storage and procedural high-order tensor synthesis.

const std = @import("std");
const simd = @import("simd_ops.zig");

pub const MAX_DIMS: usize = 8;

pub const DenseTensor = struct {
    dims: [MAX_DIMS]usize,
    ndim: usize,
    data: []f64,

    pub fn numel(self: DenseTensor) usize {
        var total: usize = 1;
        for (0..self.ndim) |k| total *= self.dims[k];
        return total;
    }

    pub fn normF(self: DenseTensor) f64 {
        return @sqrt(simd.norm2Sq(self.data));
    }
};

/// Generates a 5D smooth multivariate oscillatory + rational kernel tensor [4, 5, 4, 5, 4] (N=1600).
pub fn genSmooth5D(alloc: std.mem.Allocator) DenseTensor {
    const dims = [5]usize{ 4, 5, 4, 5, 4 };
    const total: usize = 4 * 5 * 4 * 5 * 4;
    const data = alloc.alloc(f64, total) catch unreachable;

    const weights = [5]f64{ 0.42, 0.31, 0.57, 0.24, 0.49 };
    const alphas = [5]f64{ 0.18, 0.12, 0.25, 0.15, 0.21 };

    var idx: usize = 0;
    for (0..dims[0]) |d0| {
        const x0 = @as(f64, @floatFromInt(d0)) / 3.0;
        for (0..dims[1]) |d1| {
            const x1 = @as(f64, @floatFromInt(d1)) / 4.0;
            for (0..dims[2]) |d2| {
                const x2 = @as(f64, @floatFromInt(d2)) / 3.0;
                for (0..dims[3]) |d3| {
                    const x3 = @as(f64, @floatFromInt(d3)) / 4.0;
                    for (0..dims[4]) |d4| {
                        const x4 = @as(f64, @floatFromInt(d4)) / 3.0;
                        const lin = weights[0] * x0 + weights[1] * x1 + weights[2] * x2 + weights[3] * x3 + weights[4] * x4;
                        const quad = alphas[0] * x0 * x0 + alphas[1] * x1 * x1 + alphas[2] * x2 * x2 + alphas[3] * x3 * x3 + alphas[4] * x4 * x4;
                        const mode = @sin(2.1 * lin + 0.3) + 0.85 / (1.0 + 1.4 * quad) + 0.12 * @cos(x0 * x2 - x1 * x4);
                        data[idx] = mode;
                        idx += 1;
                    }
                }
            }
        }
    }

    var padded_dims: [MAX_DIMS]usize = .{ 1, 1, 1, 1, 1, 1, 1, 1 };
    @memcpy(padded_dims[0..5], &dims);
    return .{ .dims = padded_dims, .ndim = 5, .data = data };
}

/// Generates a 6D quantum-spin-chain-like correlated tensor [4, 4, 4, 4, 4, 4] (N=4096)
/// constructed as a sum of low-rank chains plus a small local interaction perturbation.
pub fn genQuantum6D(alloc: std.mem.Allocator) DenseTensor {
    const dims = [6]usize{ 4, 4, 4, 4, 4, 4 };
    const total: usize = 4096;
    const data = alloc.alloc(f64, total) catch unreachable;

    // Precompute factor functions f_{r,k}(i_k) for rank-4 canonical sum + nearest-neighbor coupling
    var factors: [4][6][4]f64 = undefined;
    for (0..4) |r| {
        for (0..6) |k| {
            for (0..4) |i| {
                const ph = @as(f64, @floatFromInt((r + 1) * (k + 2))) * 0.37 + @as(f64, @floatFromInt(i)) * (0.45 + 0.11 * @as(f64, @floatFromInt(r)));
                factors[r][k][i] = @sin(ph) + 0.4 * @cos(ph * 0.5);
            }
        }
    }

    var idx: usize = 0;
    for (0..4) |d0| {
        for (0..4) |d1| {
            for (0..4) |d2| {
                for (0..4) |d3| {
                    for (0..4) |d4| {
                        for (0..4) |d5| {
                            const coords = [6]usize{ d0, d1, d2, d3, d4, d5 };
                            var val: f64 = 0.0;
                            for (0..4) |r| {
                                var prod: f64 = 1.0 / @as(f64, @floatFromInt(r + 1));
                                for (0..6) |k| {
                                    prod *= factors[r][k][coords[k]];
                                }
                                val += prod;
                            }
                            // Nearest-neighbor spin-coupling correction
                            var coupling: f64 = 0.0;
                            for (0..5) |k| {
                                const d = @as(f64, @floatFromInt(coords[k])) - @as(f64, @floatFromInt(coords[k + 1]));
                                coupling += @exp(-0.5 * d * d);
                            }
                            data[idx] = val + 0.04 * coupling;
                            idx += 1;
                        }
                    }
                }
            }
        }
    }

    var padded_dims: [MAX_DIMS]usize = .{ 1, 1, 1, 1, 1, 1, 1, 1 };
    @memcpy(padded_dims[0..6], &dims);
    return .{ .dims = padded_dims, .ndim = 6, .data = data };
}
