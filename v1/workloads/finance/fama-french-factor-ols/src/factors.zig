const qr_ols = @import("qr_ols.zig");

pub const SplitMix64 = struct {
    state: u64,

    pub fn next(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn uniform(self: *SplitMix64) f64 {
        return @as(f64, @floatFromInt(self.next() >> 11)) * (1.0 / 9007199254740992.0);
    }

    // Sum of 6 uniforms centered to approx N(0, 1) (variance = 6 * 1/12 = 0.5 -> * sqrt(2))
    pub fn approxNormal(self: *SplitMix64) f64 {
        var s: f64 = 0.0;
        for (0..6) |_| s += self.uniform();
        return (s - 3.0) * 1.4142135623730951;
    }
};

pub fn generateFactorMatrix(x: []f64, t_rows: usize, seed: u64) void {
    var rng = SplitMix64{ .state = seed };
    for (0..t_rows) |t| {
        const z_mkt = rng.approxNormal();
        const z_smb = rng.approxNormal();
        const z_hml = rng.approxNormal();
        const z_rmw = rng.approxNormal();
        const z_cma = rng.approxNormal();

        // Realistic correlated Fama-French daily factor returns
        const mkt = 0.00035 + 0.0105 * z_mkt;
        const smb = 0.00010 + 0.0052 * (0.20 * z_mkt + 0.98 * z_smb);
        const hml = 0.00012 + 0.0058 * (-0.15 * z_mkt + 0.95 * z_hml);
        const rmw = 0.00014 + 0.0044 * (-0.22 * z_mkt - 0.30 * z_smb + 0.92 * z_rmw);
        const cma = 0.00009 + 0.0040 * (-0.18 * z_mkt + 0.52 * z_hml + 0.83 * z_cma);

        const base = t * qr_ols.K_FACTORS;
        x[base + 0] = 1.0;
        x[base + 1] = mkt;
        x[base + 2] = smb;
        x[base + 3] = hml;
        x[base + 4] = rmw;
        x[base + 5] = cma;
    }
}

pub fn generatePortfolioReturns(
    x: []const f64,
    y: []f64,
    t_rows: usize,
    true_beta: [qr_ols.K_FACTORS]f64,
    idio_vol: f64,
    seed: u64,
) void {
    var rng = SplitMix64{ .state = seed };
    for (0..t_rows) |t| {
        const base = t * qr_ols.K_FACTORS;
        var ret: f64 = 0.0;
        for (0..qr_ols.K_FACTORS) |k| {
            ret += x[base + k] * true_beta[k];
        }
        // Add mild volatility clustering (GARCH-like heteroskedastic shock)
        const vol_scale = 0.7 + 0.6 * @abs(x[base + 1]) * 80.0;
        ret += idio_vol * vol_scale * rng.approxNormal();
        y[t] = ret;
    }
}
