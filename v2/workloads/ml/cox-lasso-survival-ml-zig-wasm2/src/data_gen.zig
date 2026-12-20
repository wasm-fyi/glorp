const std = @import("std");
const cox_math = @import("cox_math.zig");

pub const SimSpec = struct {
    n: usize,
    p: usize,
    seed: u64,
    rho: f64, // AR(1) feature correlation
    baseline_scale: f64,
    weibull_shape: f64,
    censor_rate: f64,
    tie_grid: f64, // > 0 quantizes times to induce realistic Breslow ties
    true_beta: []const f64,
};

pub fn generateSurvivalCohort(alloc: std.mem.Allocator, spec: SimSpec) !cox_math.Cohort {
    var cohort = try cox_math.Cohort.init(alloc, spec.n, spec.p);
    var rng = cox_math.SplitMix64.init(spec.seed);

    const ar_scale = @sqrt(@max(1.0 - spec.rho * spec.rho, 1e-9));
    const row_buf = try alloc.alloc(f64, spec.p);

    for (0..spec.n) |i| {
        // Correlated Gaussian covariates via AR(1) process
        var prev = rng.nextNormal();
        row_buf[0] = prev;
        for (1..spec.p) |j| {
            prev = spec.rho * prev + ar_scale * rng.nextNormal();
            row_buf[j] = prev;
        }

        var eta: f64 = 0.0;
        for (0..spec.p) |j| {
            cohort.x_col[j * spec.n + i] = row_buf[j];
            if (j < spec.true_beta.len) {
                eta += row_buf[j] * spec.true_beta[j];
            }
        }
        eta = std.math.clamp(eta, -10.0, 10.0);

        // Weibull proportional hazards event time: T = ((-log U) / (scale * exp(eta)))^(1/shape)
        const u_ev = @max(rng.nextUniform01(), 1e-12);
        const haz = spec.baseline_scale * @exp(eta);
        const raw_event_t = std.math.pow(f64, -@log(u_ev) / haz, 1.0 / spec.weibull_shape);

        // Independent exponential censoring time
        const u_cen = @max(rng.nextUniform01(), 1e-12);
        const censor_t = -@log(u_cen) / @max(spec.censor_rate, 1e-9);

        var obs_t = @min(raw_event_t, censor_t);
        const ev: u8 = if (raw_event_t <= censor_t) 1 else 0;

        if (spec.tie_grid > 0.0) {
            obs_t = @max(@floor(obs_t / spec.tie_grid + 0.5) * spec.tie_grid, spec.tie_grid);
        }

        cohort.time[i] = obs_t;
        cohort.status[i] = ev;
    }

    cohort.standardizeColumns();
    try cohort.sortAndBuildRiskBlocks(alloc);
    return cohort;
}
