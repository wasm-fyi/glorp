const std = @import("std");
const cox_math = @import("cox_math.zig");

/// Computes Harrell's Concordance Index (C-index) on a cohort given linear predictors eta.
/// Comparable pairs (i, j) have status[i] == 1 and time[i] < time[j] (or time[i] == time[j] and status[j] == 0).
pub fn concordanceIndex(cohort: *const cox_math.Cohort, beta: []const f64, eta_buf: []f64) f64 {
    const n = cohort.n;
    @memset(eta_buf, 0.0);
    for (0..cohort.p) |j| {
        const bj = beta[j];
        if (bj == 0.0) continue;
        const col = cohort.x_col[j * n .. (j + 1) * n];
        for (0..n) |i| {
            eta_buf[i] += col[i] * bj;
        }
    }

    var concordant: f64 = 0.0;
    var comparable: f64 = 0.0;
    for (0..n) |i| {
        if (cohort.status[i] == 0) continue;
        for (0..n) |j| {
            if (i == j) continue;
            if (cohort.time[i] < cohort.time[j] or (cohort.time[i] == cohort.time[j] and cohort.status[j] == 0)) {
                comparable += 1.0;
                if (eta_buf[i] > eta_buf[j]) {
                    concordant += 1.0;
                } else if (eta_buf[i] == eta_buf[j]) {
                    concordant += 0.5;
                }
            }
        }
    }
    if (comparable <= 0.0) return 0.5;
    return concordant / comparable;
}

pub fn quantizeHashF64(h: *std.hash.XxHash64, x: f64, scale: f64) void {
    const q: i64 = @intFromFloat(@round(std.math.clamp(x * scale, -1e15, 1e15)));
    h.update(std.mem.asBytes(&q));
}
