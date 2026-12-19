const std = @import("std");

pub const SymMatrix = struct {
    n: usize,
    data: []f64,

    pub fn init(alloc: std.mem.Allocator, n: usize) !SymMatrix {
        const data = try alloc.alloc(f64, n * n);
        @memset(data, 0.0);
        return .{ .n = n, .data = data };
    }

    pub inline fn get(self: SymMatrix, r: usize, c: usize) f64 {
        return self.data[r * self.n + c];
    }

    pub inline fn set(self: *SymMatrix, r: usize, c: usize, v: f64) void {
        self.data[r * self.n + c] = v;
    }

    pub fn matvec(self: SymMatrix, x: []const f64, y: []f64) void {
        const n = self.n;
        for (0..n) |i| {
            var acc: f64 = 0.0;
            const row = self.data[i * n .. (i + 1) * n];
            for (0..n) |j| {
                acc += row[j] * x[j];
            }
            y[i] = acc;
        }
    }

    pub fn quadForm(self: SymMatrix, x: []const f64) f64 {
        const n = self.n;
        var total: f64 = 0.0;
        for (0..n) |i| {
            var acc: f64 = 0.0;
            const row = self.data[i * n .. (i + 1) * n];
            for (0..n) |j| {
                acc += row[j] * x[j];
            }
            total += x[i] * acc;
        }
        return total;
    }
};

/// Synthesizes a strictly positive-definite multi-asset class covariance matrix
/// Sigma = B * F_cov * B^T + D_idio
/// across Equities, Rates, Credit, Commodities, Real Estate, and Trend CTA sleeves.
pub fn buildFactorCovariance(
    alloc: std.mem.Allocator,
    n: usize,
    regime_seed: u64,
    crisis_mult: f64,
    corr_shock: f64,
) !SymMatrix {
    var cov = try SymMatrix.init(alloc, n);
    var rng = std.Random.SplitMix64.init(regime_seed);

    const k_factors = 4;
    const betas = try alloc.alloc(f64, n * k_factors);
    const idio_var = try alloc.alloc(f64, n);

    for (0..n) |i| {
        const cls = i % 5; // 0: Equity, 1: Sovereign Bond, 2: Credit, 3: Commodity, 4: Alt/REIT
        const u = @as(f64, @floatFromInt(rng.next() >> 11)) / 9007199254740992.0;
        const b = betas[i * k_factors .. (i + 1) * k_factors];
        switch (cls) {
            0 => {
                b[0] = (0.75 + 0.55 * u) * crisis_mult;
                b[1] = -0.18 + 0.30 * corr_shock;
                b[2] = 0.25 * crisis_mult;
                b[3] = 0.12;
                idio_var[i] = (0.10 + 0.06 * u) * (0.10 + 0.06 * u);
            },
            1 => {
                b[0] = -0.22 + 0.50 * corr_shock;
                b[1] = 0.85 * crisis_mult;
                b[2] = 0.10;
                b[3] = -0.15;
                idio_var[i] = (0.04 + 0.025 * u) * (0.04 + 0.025 * u);
            },
            2 => {
                b[0] = (0.35 + 0.20 * u) * crisis_mult;
                b[1] = 0.40;
                b[2] = 0.45 * crisis_mult;
                b[3] = 0.05;
                idio_var[i] = (0.05 + 0.03 * u) * (0.05 + 0.03 * u);
            },
            3 => {
                b[0] = 0.20 + 0.25 * corr_shock;
                b[1] = -0.25;
                b[2] = 0.72 * crisis_mult;
                b[3] = 0.40;
                idio_var[i] = (0.13 + 0.07 * u) * (0.13 + 0.07 * u);
            },
            else => {
                b[0] = 0.45 * crisis_mult;
                b[1] = 0.15;
                b[2] = 0.20;
                b[3] = 0.65 * (0.8 + 0.4 * u);
                idio_var[i] = (0.09 + 0.05 * u) * (0.09 + 0.05 * u);
            },
        }
    }

    const f_vols = [k_factors]f64{ 0.16, 0.065, 0.14, 0.11 };
    for (0..n) |i| {
        for (i..n) |j| {
            var c: f64 = 0.0;
            for (0..k_factors) |f| {
                const fv = f_vols[f] * f_vols[f];
                c += betas[i * k_factors + f] * betas[j * k_factors + f] * fv;
            }
            if (i == j) {
                c += idio_var[i];
            }
            cov.set(i, j, c);
            cov.set(j, i, c);
        }
    }

    return cov;
}
