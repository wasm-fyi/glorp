const std = @import("std");
const sobol = @import("sobol.zig");
const halton = @import("halton.zig");

const U32x4 = sobol.U32x4;
const F64x2 = sobol.F64x2;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn quantizeF64(val: f64, scale: f64) u64 {
    const clamped = std.math.clamp(val * scale, -9.0e15, 9.0e15);
    const rounded: i64 = @intFromFloat(@round(clamped));
    return @bitCast(rounded);
}

/// Evaluate 3 high-dimensional integrands on a 32-D point x in (0, 1)^32 using SIMD128 F64x2 pairs:
///  f0: Exponentially damped separable product (exact integral = 1.0)
///  f1: Genz oscillatory cosine integrand in 32-D
///  f2: Smooth multi-asset geometric Asian basket option payoff proxy
inline fn evalIntegrands32(x: *const [sobol.DIMS]f64) [3]f64 {
    var prod_sep: f64 = 1.0;
    var sum_osc: f64 = 0.0;
    var sum_log_asset: f64 = 0.0;

    var i: usize = 0;
    while (i < sobol.DIMS) : (i += 2) {
        const vx = F64x2{ x[i], x[i + 1] };
        const w0 = F64x2{
            0.35 / @as(f64, @floatFromInt(i + 2)),
            0.35 / @as(f64, @floatFromInt(i + 3)),
        };
        const half: F64x2 = @splat(0.5);
        const ones: F64x2 = @splat(1.0);
        const term = ones + w0 * (vx - half);
        prod_sep *= term[0] * term[1];

        const weight_osc = F64x2{
            1.2 / @as(f64, @floatFromInt((i + 1) * (i + 1))),
            1.2 / @as(f64, @floatFromInt((i + 2) * (i + 2))),
        };
        const scaled = vx * weight_osc;
        sum_osc += scaled[0] + scaled[1];

        // Logit-like smooth transform of uniform variates for drift + volatility
        const centered = (vx - half) * @as(F64x2, @splat(0.22));
        sum_log_asset += (centered[0] + centered[1]) / @as(f64, @floatFromInt((i >> 1) + 2));
    }

    const f0 = prod_sep;
    const f1 = @cos(0.75 + sum_osc);
    const basket_val = @exp(0.05 + sum_log_asset);
    const f2 = @max(basket_val - 0.98, 0.0);

    return .{ f0, f1, f2 };
}

fn runSobolScrambled(gen: *sobol.Sobol32, n_samples: usize, seed_base: u32) [3]f64 {
    gen.reset();
    var sums = [3]f64{ 0.0, 0.0, 0.0 };
    var pt: [sobol.DIMS]f64 = undefined;

    for (0..n_samples) |_| {
        gen.nextRaw();
        inline for (0..sobol.VEC_GROUPS) |g| {
            const seed_vec = U32x4{
                seed_base +% @as(u32, @intCast(g * 4 + 0)) *% 0x9e3779b9,
                seed_base +% @as(u32, @intCast(g * 4 + 1)) *% 0x9e3779b9,
                seed_base +% @as(u32, @intCast(g * 4 + 2)) *% 0x9e3779b9,
                seed_base +% @as(u32, @intCast(g * 4 + 3)) *% 0x9e3779b9,
            };
            const scrambled = if (seed_base == 0)
                gen.state[g]
            else
                sobol.owenScrambleVec4(gen.state[g], seed_vec);

            const arr: [4]u32 = scrambled;
            inline for (0..4) |lane| {
                pt[g * 4 + lane] = sobol.u32ToUnitF64(arr[lane]);
            }
        }
        const vals = evalIntegrands32(&pt);
        sums[0] += vals[0];
        sums[1] += vals[1];
        sums[2] += vals[2];
    }

    const inv_n = 1.0 / @as(f64, @floatFromInt(n_samples));
    return .{ sums[0] * inv_n, sums[1] * inv_n, sums[2] * inv_n };
}

fn runHalton(n_samples: usize) [3]f64 {
    var sums = [3]f64{ 0.0, 0.0, 0.0 };
    var pt: [halton.HALTON_DIMS]f64 = undefined;

    for (1..n_samples + 1) |i| {
        halton.evalHaltonPoint(@intCast(i), &pt);
        const vals = evalIntegrands32(&pt);
        sums[0] += vals[0];
        sums[1] += vals[1];
        sums[2] += vals[2];
    }

    const inv_n = 1.0 / @as(f64, @floatFromInt(n_samples));
    return .{ sums[0] * inv_n, sums[1] * inv_n, sums[2] * inv_n };
}

pub export fn benchmark() u64 {
    var gen = sobol.Sobol32.init();

    // 1. Unscrambled 32-D Joe-Kuo Sobol integration (16384 points = 2^14)
    const sobol_unscrambled = runSobolScrambled(&gen, 16384, 0);
    // Exact integral of f0 on [0,1]^32 is 1.0; verify QMC accuracy < 5e-4
    if (@abs(sobol_unscrambled[0] - 1.0) > 5e-4) return 0xDEAD0001;

    // 2. Owen-scrambled RQMC across 4 independent scrambles (4096 points each = 16384 points)
    const seeds = [_]u32{ 0x13579BDF, 0x2468ACE0, 0xA5A55A5A, 0xF00DCAFE };
    var rqmc_mean = [3]f64{ 0.0, 0.0, 0.0 };
    var h: u64 = 14695981039346656037;

    for (seeds) |s| {
        const res = runSobolScrambled(&gen, 4096, s);
        for (0..3) |k| {
            rqmc_mean[k] += res[k] * 0.25;
            h = fnvMix(h, quantizeF64(res[k], 1e9));
        }
    }
    if (@abs(rqmc_mean[0] - 1.0) > 1e-3) return 0xDEAD0002;

    // 3. Scrambled Halton integration (8192 points)
    const halton_res = runHalton(8192);
    if (@abs(halton_res[0] - 1.0) > 2e-3) return 0xDEAD0003;

    // Verify Sobol and Halton agree closely on smooth Genz cosine and Asian payoff integrals
    if (@abs(sobol_unscrambled[1] - halton_res[1]) > 5e-3) return 0xDEAD0004;
    if (@abs(sobol_unscrambled[2] - halton_res[2]) > 5e-3) return 0xDEAD0005;

    for (0..3) |k| {
        h = fnvMix(h, quantizeF64(sobol_unscrambled[k], 1e9));
        h = fnvMix(h, quantizeF64(rqmc_mean[k], 1e9));
        h = fnvMix(h, quantizeF64(halton_res[k], 1e9));
    }

    return h;
}
