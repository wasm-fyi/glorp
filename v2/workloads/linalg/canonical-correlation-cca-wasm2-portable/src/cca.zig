const std = @import("std");
const Allocator = std.mem.Allocator;
const linalg = @import("linalg.zig");
const Mat = linalg.Mat;

pub const InstanceSpec = struct {
    n_train: usize,
    n_val: usize,
    p: usize,
    q: usize,
    k_latent: usize,
    lambda_x: f64,
    lambda_y: f64,
    noise_x: f64,
    noise_y: f64,
    seed: u64,
};

pub const INSTANCES = [_]InstanceSpec{
    .{
        .n_train = 128,
        .n_val = 64,
        .p = 12,
        .q = 10,
        .k_latent = 4,
        .lambda_x = 1.0e-2,
        .lambda_y = 1.0e-2,
        .noise_x = 0.35,
        .noise_y = 0.40,
        .seed = 0xCCA1_0001_FEED_BEEF,
    },
    .{
        .n_train = 192,
        .n_val = 96,
        .p = 16,
        .q = 14,
        .k_latent = 5,
        .lambda_x = 5.0e-3,
        .lambda_y = 5.0e-3,
        .noise_x = 0.30,
        .noise_y = 0.35,
        .seed = 0xCCA2_0002_CAFE_BABE,
    },
    .{
        .n_train = 256,
        .n_val = 128,
        .p = 20,
        .q = 16,
        .k_latent = 6,
        .lambda_x = 2.0e-2,
        .lambda_y = 1.0e-2,
        .noise_x = 0.40,
        .noise_y = 0.45,
        .seed = 0xCCA3_0003_DEAD_C0DE,
    },
};

pub const CcaReport = struct {
    k: usize,
    k_latent: usize,
    singular_values: []f64,
    val_correlations: []f64,
    whitening_err_x: f64,
    whitening_err_y: f64,
    svd_recon_err: f64,
    ortho_err_a: f64,
    ortho_err_b: f64,
    cross_diag_err: f64,
    a_norm: f64,
    b_norm: f64,
};

fn nextUniform01(rng: *std.Random.SplitMix64) f64 {
    const mantissa = rng.next() >> 11;
    return @as(f64, @floatFromInt(mantissa)) * (1.0 / 9007199254740992.0);
}

/// Approximate standard normal N(0, 1) via Irwin-Hall (sum of 12 uniforms - 6).
fn nextNormal(rng: *std.Random.SplitMix64) f64 {
    var acc: f64 = 0.0;
    for (0..12) |_| {
        acc += nextUniform01(rng);
    }
    return acc - 6.0;
}

const Dataset = struct {
    x_train: Mat,
    y_train: Mat,
    x_val: Mat,
    y_val: Mat,
};

fn synthesizeDataset(alloc: Allocator, spec: InstanceSpec) !Dataset {
    var rng = std.Random.SplitMix64.init(spec.seed);

    const mu_x = try alloc.alloc(f64, spec.p);
    defer alloc.free(mu_x);
    const mu_y = try alloc.alloc(f64, spec.q);
    defer alloc.free(mu_y);

    for (0..spec.p) |j| mu_x[j] = (nextUniform01(&rng) - 0.5) * 3.0;
    for (0..spec.q) |j| mu_y[j] = (nextUniform01(&rng) - 0.5) * 3.0;

    // Latent loading matrices W_x (p x k_latent), W_y (q x k_latent)
    const wx = try Mat.init(alloc, spec.p, spec.k_latent);
    defer alloc.free(wx.data);
    const wy = try Mat.init(alloc, spec.q, spec.k_latent);
    defer alloc.free(wy.data);

    for (0..spec.k_latent) |f| {
        const gain = 1.6 / (1.0 + 0.45 * @as(f64, @floatFromInt(f)));
        for (0..spec.p) |j| {
            wx.set(j, f, nextNormal(&rng) * gain / @sqrt(@as(f64, @floatFromInt(spec.p))));
        }
        for (0..spec.q) |j| {
            wy.set(j, f, nextNormal(&rng) * gain / @sqrt(@as(f64, @floatFromInt(spec.q))));
        }
    }

    const x_train = try Mat.init(alloc, spec.n_train, spec.p);
    const y_train = try Mat.init(alloc, spec.n_train, spec.q);
    const x_val = try Mat.init(alloc, spec.n_val, spec.p);
    const y_val = try Mat.init(alloc, spec.n_val, spec.q);

    const z = try alloc.alloc(f64, spec.k_latent);
    defer alloc.free(z);

    try fillSplit(&rng, x_train, y_train, wx, wy, mu_x, mu_y, z, spec.noise_x, spec.noise_y);
    try fillSplit(&rng, x_val, y_val, wx, wy, mu_x, mu_y, z, spec.noise_x, spec.noise_y);

    return .{
        .x_train = x_train,
        .y_train = y_train,
        .x_val = x_val,
        .y_val = y_val,
    };
}

fn fillSplit(
    rng: *std.Random.SplitMix64,
    x_mat: Mat,
    y_mat: Mat,
    wx: Mat,
    wy: Mat,
    mu_x: []const f64,
    mu_y: []const f64,
    z: []f64,
    noise_x: f64,
    noise_y: f64,
) !void {
    const n = x_mat.rows;
    const p = x_mat.cols;
    const q = y_mat.cols;
    const k_lat = z.len;

    for (0..n) |i| {
        for (0..k_lat) |f| {
            z[f] = nextNormal(rng);
        }
        const xr = x_mat.row(i);
        var prev_eps_x: f64 = 0.0;
        for (0..p) |j| {
            var val = mu_x[j];
            for (0..k_lat) |f| {
                val += wx.at(j, f) * z[f];
            }
            const eps = nextNormal(rng);
            // Mild correlated feature noise so ridge regularization is exercised.
            val += noise_x * (0.85 * eps + 0.30 * prev_eps_x);
            prev_eps_x = eps;
            xr[j] = val;
        }

        const yr = y_mat.row(i);
        var prev_eps_y: f64 = 0.0;
        for (0..q) |j| {
            var val = mu_y[j];
            for (0..k_lat) |f| {
                val += wy.at(j, f) * z[f];
            }
            const eps = nextNormal(rng);
            val += noise_y * (0.85 * eps + 0.30 * prev_eps_y);
            prev_eps_y = eps;
            yr[j] = val;
        }
    }
}

pub fn runCcaInstance(alloc: Allocator, spec: InstanceSpec) !CcaReport {
    const ds = try synthesizeDataset(alloc, spec);

    // 1. Center training views and compute sample covariance / cross-covariance matrices
    const cx_train = try linalg.centerAndTranspose(alloc, ds.x_train);
    const cy_train = try linalg.centerAndTranspose(alloc, ds.y_train);

    const cxx = try linalg.sampleCovariance(alloc, cx_train.centered_t, cx_train.centered_t, spec.n_train);
    const cyy = try linalg.sampleCovariance(alloc, cy_train.centered_t, cy_train.centered_t, spec.n_train);
    const cxy = try linalg.sampleCovariance(alloc, cx_train.centered_t, cy_train.centered_t, spec.n_train);

    // 2. Ridge regularization: C_xx + lambda_x I, C_yy + lambda_y I
    linalg.addRidgeInPlace(cxx, spec.lambda_x);
    linalg.addRidgeInPlace(cyy, spec.lambda_y);

    // 3. Symmetric Jacobi eigendecomposition to obtain C_xx^{-1/2} and C_yy^{-1/2}
    const eig_x = try linalg.jacobiEigenSymmetric(alloc, cxx);
    const eig_y = try linalg.jacobiEigenSymmetric(alloc, cyy);
    const cxx_inv_sqrt = try linalg.inverseSqrtSym(alloc, eig_x);
    const cyy_inv_sqrt = try linalg.inverseSqrtSym(alloc, eig_y);

    // Verify whitening transforms: C^{-1/2} * C_reg * C^{-1/2} == I
    const wx_tmp = try linalg.matmul(alloc, cxx_inv_sqrt, cxx);
    const wx_id = try linalg.matmul(alloc, wx_tmp, cxx_inv_sqrt);
    const whitening_err_x = linalg.frobeniusNormDiffIdentity(wx_id);

    const wy_tmp = try linalg.matmul(alloc, cyy_inv_sqrt, cyy);
    const wy_id = try linalg.matmul(alloc, wy_tmp, cyy_inv_sqrt);
    const whitening_err_y = linalg.frobeniusNormDiffIdentity(wy_id);

    // 4. Whitened cross-covariance T = C_xx^{-1/2} * C_xy * C_yy^{-1/2}
    const t_left = try linalg.matmul(alloc, cxx_inv_sqrt, cxy);
    const t_mat = try linalg.matmul(alloc, t_left, cyy_inv_sqrt);

    // 5. Thin SVD: T = U * diag(S) * V^T via one-sided Jacobi SVD
    const svd = try linalg.jacobiSvd(alloc, t_mat);
    const k = svd.s.len;

    // Verify SVD reconstruction error ||T - U * diag(S) * V^T||_F
    const u_scaled = try Mat.init(alloc, svd.u.rows, k);
    for (0..svd.u.rows) |r| {
        for (0..k) |c| {
            u_scaled.set(r, c, svd.u.at(r, c) * svd.s[c]);
        }
    }
    const vt = try linalg.transpose(alloc, svd.v);
    const t_recon = try linalg.matmul(alloc, u_scaled, vt);
    const svd_recon_err = linalg.frobeniusNormDiff(t_mat, t_recon);

    // 6. Recover canonical weights A = C_xx^{-1/2} * U, B = C_yy^{-1/2} * V
    const a_weights = try linalg.matmul(alloc, cxx_inv_sqrt, svd.u);
    const b_weights = try linalg.matmul(alloc, cyy_inv_sqrt, svd.v);

    // 7. Verify orthonormality A^T C_xx_reg A ≈ I, B^T C_yy_reg B ≈ I, A^T C_xy B ≈ diag(S)
    const cxx_a = try linalg.matmul(alloc, cxx, a_weights);
    const gram_a = try linalg.matmulAtB(alloc, a_weights, cxx_a);
    const ortho_err_a = linalg.frobeniusNormDiffIdentity(gram_a);

    const cyy_b = try linalg.matmul(alloc, cyy, b_weights);
    const gram_b = try linalg.matmulAtB(alloc, b_weights, cyy_b);
    const ortho_err_b = linalg.frobeniusNormDiffIdentity(gram_b);

    const cxy_b = try linalg.matmul(alloc, cxy, b_weights);
    const cross_ab = try linalg.matmulAtB(alloc, a_weights, cxy_b);
    const diag_s = try Mat.init(alloc, k, k);
    for (0..k) |i| diag_s.set(i, i, svd.s[i]);
    const cross_diag_err = linalg.frobeniusNormDiff(cross_ab, diag_s);

    // 8. Evaluate out-of-sample canonical correlations on held-out validation views
    const x_val_c = try linalg.centerWithMeans(alloc, ds.x_val, cx_train.means);
    const y_val_c = try linalg.centerWithMeans(alloc, ds.y_val, cy_train.means);

    const u_val = try linalg.matmul(alloc, x_val_c, a_weights);
    const v_val = try linalg.matmul(alloc, y_val_c, b_weights);

    const u_val_t = try linalg.transpose(alloc, u_val);
    const v_val_t = try linalg.transpose(alloc, v_val);

    const val_corrs = try alloc.alloc(f64, k);
    for (0..k) |j| {
        val_corrs[j] = linalg.pearsonCorrelation(u_val_t.rowConst(j), v_val_t.rowConst(j));
    }

    return .{
        .k = k,
        .k_latent = spec.k_latent,
        .singular_values = svd.s,
        .val_correlations = val_corrs,
        .whitening_err_x = whitening_err_x,
        .whitening_err_y = whitening_err_y,
        .svd_recon_err = svd_recon_err,
        .ortho_err_a = ortho_err_a,
        .ortho_err_b = ortho_err_b,
        .cross_diag_err = cross_diag_err,
        .a_norm = linalg.frobeniusNorm(a_weights),
        .b_norm = linalg.frobeniusNorm(b_weights),
    };
}
