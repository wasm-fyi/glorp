const std = @import("std");
const tape_mod = @import("tape.zig");
const model_mod = @import("mc_model.zig");

const WengertTape = tape_mod.WengertTape;
const NUM_PARAMS = tape_mod.NUM_PARAMS;
const NUM_ASSETS = model_mod.NUM_ASSETS;
const NUM_STEPS = model_mod.NUM_STEPS;
const ModelParams = model_mod.ModelParams;

const Rng = struct {
    state: u64,

    inline fn nextU64(self: *Rng) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    inline fn nextU01(self: *Rng) f64 {
        const r = (self.nextU64() >> 11) + 1;
        return @as(f64, @floatFromInt(r)) * (1.0 / 9007199254740994.0);
    }

    /// Box-Muller standard normal pair.
    inline fn nextNormalPair(self: *Rng) struct { a: f64, b: f64 } {
        const unif_a = self.nextU01();
        const unif_b = self.nextU01();
        const mag = @sqrt(-2.0 * @log(unif_a));
        const theta = 6.283185307179586 * unif_b;
        return .{
            .a = mag * @cos(theta),
            .b = mag * @sin(theta),
        };
    }
};

pub const AadResult = struct {
    price: f64,
    std_err: f64,
    greeks: [NUM_PARAMS]f64,
    fd_delta0: f64,
    total_nodes: u64,
};

pub fn runAadPricing(tape: *WengertTape, params: *const ModelParams, num_paths: usize) AadResult {
    tape.resetAll();
    const pv = model_mod.loadParamsOnTape(tape, params);
    const checkpoint = tape.len;

    var rng = Rng{ .state = 0x4141445f_4d43_3634 };
    const maturity = 1.5;
    const strike = 102.0;

    var price_sum: f64 = 0.0;
    var price_sq_sum: f64 = 0.0;
    var greek_sums: [NUM_PARAMS]f64 = @splat(0.0);

    var z_steps: [NUM_STEPS][NUM_ASSETS]f64 = undefined;
    var z_vol_steps: [NUM_STEPS]f64 = undefined;

    const loadings_f32 = [4]f32{
        @floatCast(params.corr_loadings[0]),
        @floatCast(params.corr_loadings[1]),
        @floatCast(params.corr_loadings[2]),
        @floatCast(params.corr_loadings[3]),
    };

    // Batch 16 paths per Wengert tape recording & single reverse-mode sweep
    // so Memory64 tape holds ~80K-100K nodes per sweep and accumulates ~1.5M+ total nodes.
    const batch_size: usize = 8;
    const num_batches = num_paths / batch_size;

    for (0..num_batches) |_| {
        tape.resetToCheckpoint(checkpoint);
        var batch_acc = tape.pushLeaf(0.0);

        for (0..batch_size) |_| {
            for (0..NUM_STEPS) |s| {
                var z_raw: [NUM_ASSETS]f32 = undefined;
                var a: usize = 0;
                while (a < NUM_ASSETS) : (a += 2) {
                    const pair = rng.nextNormalPair();
                    z_raw[a] = @floatCast(pair.a);
                    z_raw[a + 1] = @floatCast(pair.b);
                }
                const vp = rng.nextNormalPair();
                z_vol_steps[s] = vp.a;

                const z_fac = [4]f32{
                    @floatCast(vp.a),
                    @floatCast(vp.b),
                    @floatCast(vp.a * 0.70710678 + vp.b * 0.70710678),
                    @floatCast(vp.a * 0.70710678 - vp.b * 0.70710678),
                };
                model_mod.simdCombineNormals(&z_raw, z_fac, loadings_f32, &z_steps[s]);
            }

            const p_var = model_mod.simulatePathOnTape(tape, &pv, &z_steps, &z_vol_steps, maturity, strike);
            price_sum += p_var.val;
            price_sq_sum += p_var.val * p_var.val;
            batch_acc = tape.add(batch_acc, p_var);
        }

        const batch_mean = tape.scale(batch_acc, 1.0 / @as(f64, @floatFromInt(batch_size)));
        tape.reverseSweep(batch_mean.idx);

        for (0..NUM_PARAMS) |k| {
            greek_sums[k] += tape.adjoints[k];
        }
    }

    const f_paths: f64 = @floatFromInt(num_paths);
    const f_batches: f64 = @floatFromInt(num_batches);
    const mean_price = price_sum / f_paths;
    const variance = @max(0.0, (price_sq_sum / f_paths) - mean_price * mean_price);

    var out: AadResult = undefined;
    out.price = mean_price;
    out.std_err = @sqrt(variance / f_paths);
    for (0..NUM_PARAMS) |k| {
        out.greeks[k] = greek_sums[k] / f_batches;
    }
    out.total_nodes = tape.total_nodes_recorded;

    // Cross-check Delta[0] with central finite-difference bump on first 64 paths
    var bumped_up = params.*;
    var bumped_dn = params.*;
    const eps = 0.25;
    bumped_up.spots[0] += eps;
    bumped_dn.spots[0] -= eps;
    const p_up = evalForwardPriceOnly(tape, &bumped_up, 64, maturity, strike);
    const p_dn = evalForwardPriceOnly(tape, &bumped_dn, 64, maturity, strike);
    out.fd_delta0 = (p_up - p_dn) / (2.0 * eps);

    return out;
}

fn evalForwardPriceOnly(
    tape: *WengertTape,
    params: *const ModelParams,
    n_paths: usize,
    maturity: f64,
    strike: f64,
) f64 {
    var rng = Rng{ .state = 0x4141445f_4d43_3634 };
    var z_steps: [NUM_STEPS][NUM_ASSETS]f64 = undefined;
    var z_vol_steps: [NUM_STEPS]f64 = undefined;
    const loadings_f32 = [4]f32{
        @floatCast(params.corr_loadings[0]),
        @floatCast(params.corr_loadings[1]),
        @floatCast(params.corr_loadings[2]),
        @floatCast(params.corr_loadings[3]),
    };

    var sum: f64 = 0.0;
    for (0..n_paths) |_| {
        tape.len = 0;
        const pv = model_mod.loadParamsOnTape(tape, params);
        for (0..NUM_STEPS) |s| {
            var z_raw: [NUM_ASSETS]f32 = undefined;
            var a: usize = 0;
            while (a < NUM_ASSETS) : (a += 2) {
                const pair = rng.nextNormalPair();
                z_raw[a] = @floatCast(pair.a);
                z_raw[a + 1] = @floatCast(pair.b);
            }
            const vp = rng.nextNormalPair();
            z_vol_steps[s] = vp.a;
            const z_fac = [4]f32{
                @floatCast(vp.a),
                @floatCast(vp.b),
                @floatCast(vp.a * 0.70710678 + vp.b * 0.70710678),
                @floatCast(vp.a * 0.70710678 - vp.b * 0.70710678),
            };
            model_mod.simdCombineNormals(&z_raw, z_fac, loadings_f32, &z_steps[s]);
        }
        const p_var = model_mod.simulatePathOnTape(tape, &pv, &z_steps, &z_vol_steps, maturity, strike);
        sum += p_var.val;
    }
    return sum / @as(f64, @floatFromInt(n_paths));
}
