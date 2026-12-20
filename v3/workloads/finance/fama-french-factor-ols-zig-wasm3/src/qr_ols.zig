const std = @import("std");

pub const K_FACTORS: usize = 6; // [Intercept, Mkt-RF, SMB, HML, RMW, CMA]

pub const QrFactorization = struct {
    t_rows: usize,
    // Householder matrix work buffer (t_rows * K_FACTORS, column-major)
    work: []f64,
    tau: [K_FACTORS]f64,
    r: [K_FACTORS][K_FACTORS]f64,
    r_inv: [K_FACTORS][K_FACTORS]f64,
    xtx_inv: [K_FACTORS][K_FACTORS]f64,

    pub fn init(alloc: std.mem.Allocator, t_rows: usize) !QrFactorization {
        const work = try alloc.alloc(f64, t_rows * K_FACTORS);
        return .{
            .t_rows = t_rows,
            .work = work,
            .tau = @splat(0.0),
            .r = @splat(@splat(0.0)),
            .r_inv = @splat(@splat(0.0)),
            .xtx_inv = @splat(@splat(0.0)),
        };
    }

    pub fn factorize(self: *QrFactorization, x_row_major: []const f64) bool {
        const t = self.t_rows;
        // Copy row-major (t x 6) into column-major work buffer
        for (0..t) |row| {
            for (0..K_FACTORS) |col| {
                self.work[col * t + row] = x_row_major[row * K_FACTORS + col];
            }
        }

        for (0..K_FACTORS) |k| {
            const col_k = self.work[k * t .. (k + 1) * t];
            var norm_sq: f64 = 0.0;
            for (k..t) |i| {
                norm_sq += col_k[i] * col_k[i];
            }
            const norm = @sqrt(norm_sq);
            if (norm < 1e-14) return false;

            const x0 = col_k[k];
            const alpha = if (x0 >= 0.0) -norm else norm;
            const v0 = x0 - alpha;
            col_k[k] = 1.0;

            var v_sq: f64 = 1.0;
            for (k + 1 .. t) |i| {
                col_k[i] /= v0;
                v_sq += col_k[i] * col_k[i];
            }
            const tau_k = 2.0 / v_sq;
            self.tau[k] = tau_k;
            self.r[k][k] = alpha;

            // Apply H_k = I - tau_k * v * v^T to remaining columns j > k
            for (k + 1 .. K_FACTORS) |j| {
                const col_j = self.work[j * t .. (j + 1) * t];
                var dot: f64 = col_j[k];
                for (k + 1 .. t) |i| {
                    dot += col_k[i] * col_j[i];
                }
                const scale = tau_k * dot;
                col_j[k] -= scale;
                for (k + 1 .. t) |i| {
                    col_j[i] -= scale * col_k[i];
                }
                self.r[k][j] = col_j[k];
            }
            for (0..k) |r_row| {
                _ = r_row;
            }
        }

        // Zero lower triangle of R explicitly
        for (0..K_FACTORS) |i| {
            for (0..i) |j| {
                self.r[i][j] = 0.0;
            }
        }

        // Invert upper triangular R via back-substitution
        for (0..K_FACTORS) |col| {
            for (0..K_FACTORS) |row| {
                self.r_inv[row][col] = 0.0;
            }
            if (@abs(self.r[col][col]) < 1e-13) return false;
            self.r_inv[col][col] = 1.0 / self.r[col][col];
            var i: usize = col;
            while (i > 0) {
                i -= 1;
                var sum: f64 = 0.0;
                for (i + 1 .. col + 1) |m| {
                    sum -= self.r[i][m] * self.r_inv[m][col];
                }
                self.r_inv[i][col] = sum / self.r[i][i];
            }
        }

        // (X^T X)^(-1) = R^(-1) * R^(-T)
        for (0..K_FACTORS) |i| {
            for (0..K_FACTORS) |j| {
                var s: f64 = 0.0;
                const start = @max(i, j);
                for (start..K_FACTORS) |m| {
                    s += self.r_inv[i][m] * self.r_inv[j][m];
                }
                self.xtx_inv[i][j] = s;
            }
        }
        return true;
    }

    pub fn applyQt(self: *const QrFactorization, y: []const f64, qty: []f64) void {
        const t = self.t_rows;
        @memcpy(qty[0..t], y[0..t]);
        for (0..K_FACTORS) |k| {
            const col_k = self.work[k * t .. (k + 1) * t];
            var dot: f64 = qty[k];
            for (k + 1 .. t) |i| {
                dot += col_k[i] * qty[i];
            }
            const scale = self.tau[k] * dot;
            qty[k] -= scale;
            for (k + 1 .. t) |i| {
                qty[i] -= scale * col_k[i];
            }
        }
    }

    pub fn applyQ(self: *const QrFactorization, v: []const f64, qv: []f64) void {
        const t = self.t_rows;
        @memcpy(qv[0..t], v[0..t]);
        var k: usize = K_FACTORS;
        while (k > 0) {
            k -= 1;
            const col_k = self.work[k * t .. (k + 1) * t];
            var dot: f64 = qv[k];
            for (k + 1 .. t) |i| {
                dot += col_k[i] * qv[i];
            }
            const scale = self.tau[k] * dot;
            qv[k] -= scale;
            for (k + 1 .. t) |i| {
                qv[i] -= scale * col_k[i];
            }
        }
    }
};

pub const OlsResult = struct {
    beta: [K_FACTORS]f64,
    se_ols: [K_FACTORS]f64,
    se_hc1: [K_FACTORS]f64,
    t_stat: [K_FACTORS]f64,
    t_stat_hc1: [K_FACTORS]f64,
    r_squared: f64,
    adj_r_squared: f64,
    residual_vol_ann: f64,
    annualized_alpha: f64,
    info_ratio: f64,
    max_normal_eq_err: f64,
};

pub fn solveOls(
    qr: *const QrFactorization,
    x_row_major: []const f64,
    y: []const f64,
    scratch: []f64,
) OlsResult {
    const t = qr.t_rows;
    qr.applyQt(y, scratch);

    var beta: [K_FACTORS]f64 = @splat(0.0);
    var i: usize = K_FACTORS;
    while (i > 0) {
        i -= 1;
        var sum = scratch[i];
        for (i + 1 .. K_FACTORS) |j| {
            sum -= qr.r[i][j] * beta[j];
        }
        beta[i] = sum / qr.r[i][i];
    }

    // Compute residuals r = y - X*beta, RSS, TSS, and White HC1 meat S = X^T diag(r^2) X
    var y_mean: f64 = 0.0;
    for (0..t) |row| y_mean += y[row];
    y_mean /= @as(f64, @floatFromInt(t));

    var rss: f64 = 0.0;
    var tss: f64 = 0.0;
    var meat: [K_FACTORS][K_FACTORS]f64 = @splat(@splat(0.0));
    var xtr: [K_FACTORS]f64 = @splat(0.0);

    for (0..t) |row| {
        const x_row = x_row_major[row * K_FACTORS .. (row + 1) * K_FACTORS];
        var y_hat: f64 = 0.0;
        for (0..K_FACTORS) |c| y_hat += x_row[c] * beta[c];
        const resid = y[row] - y_hat;
        const r2 = resid * resid;
        rss += r2;
        const dy = y[row] - y_mean;
        tss += dy * dy;

        for (0..K_FACTORS) |a| {
            xtr[a] += x_row[a] * resid;
            for (a..K_FACTORS) |b| {
                meat[a][b] += r2 * x_row[a] * x_row[b];
            }
        }
    }
    for (0..K_FACTORS) |a| {
        for (0..a) |b| {
            meat[a][b] = meat[b][a];
        }
    }

    var max_err: f64 = 0.0;
    for (0..K_FACTORS) |c| {
        const e = @abs(xtr[c]);
        if (e > max_err) max_err = e;
    }

    const df_resid = @as(f64, @floatFromInt(t - K_FACTORS));
    const df_tot = @as(f64, @floatFromInt(t - 1));
    const sigma2 = rss / df_resid;
    const hc1_scale = @as(f64, @floatFromInt(t)) / df_resid;

    // Sandwich variance diagonal: diag( (X^T X)^-1 * meat * (X^T X)^-1 ) * hc1_scale
    var tmp: [K_FACTORS][K_FACTORS]f64 = undefined;
    for (0..K_FACTORS) |a| {
        for (0..K_FACTORS) |b| {
            var s: f64 = 0.0;
            for (0..K_FACTORS) |m| s += qr.xtx_inv[a][m] * meat[m][b];
            tmp[a][b] = s;
        }
    }

    var se_ols: [K_FACTORS]f64 = undefined;
    var se_hc1: [K_FACTORS]f64 = undefined;
    var t_stat: [K_FACTORS]f64 = undefined;
    var t_stat_hc1: [K_FACTORS]f64 = undefined;
    for (0..K_FACTORS) |a| {
        const var_ols = @max(1e-24, sigma2 * qr.xtx_inv[a][a]);
        se_ols[a] = @sqrt(var_ols);
        t_stat[a] = beta[a] / se_ols[a];

        var var_hc1: f64 = 0.0;
        for (0..K_FACTORS) |m| var_hc1 += tmp[a][m] * qr.xtx_inv[m][a];
        var_hc1 = @max(1e-24, hc1_scale * var_hc1);
        se_hc1[a] = @sqrt(var_hc1);
        t_stat_hc1[a] = beta[a] / se_hc1[a];
    }

    const r_sq = if (tss > 1e-18) 1.0 - (rss / tss) else 0.0;
    const adj_r_sq = 1.0 - (1.0 - r_sq) * (df_tot / df_resid);
    const te_daily = @sqrt(sigma2);
    const te_ann = te_daily * @sqrt(252.0);
    const alpha_ann = beta[0] * 252.0;
    const ir = if (te_ann > 1e-12) alpha_ann / te_ann else 0.0;

    return .{
        .beta = beta,
        .se_ols = se_ols,
        .se_hc1 = se_hc1,
        .t_stat = t_stat,
        .t_stat_hc1 = t_stat_hc1,
        .r_squared = r_sq,
        .adj_r_squared = adj_r_sq,
        .residual_vol_ann = te_ann,
        .annualized_alpha = alpha_ann,
        .info_ratio = ir,
        .max_normal_eq_err = max_err,
    };
}
