const std = @import("std");

pub const Dataset = struct {
    n_samples: usize,
    n_features: usize,
    n_classes: usize,
    x: []f64, // [n_samples * n_features]
    y: []u16, // [n_samples]
};

pub fn paramCount(ds: *const Dataset) usize {
    return ds.n_classes * (ds.n_features + 1);
}

/// Evaluates average cross-entropy + (lambda / 2) * ||W||_F^2 (excluding biases)
/// and writes exact analytical gradient into `grad_out` if provided.
pub fn evalObjectiveAndGrad(
    ds: *const Dataset,
    params: []const f64,
    l2_lambda: f64,
    grad_out: ?[]f64,
    logits_scratch: []f64,
) f64 {
    const k = ds.n_classes;
    const d = ds.n_features;
    const stride = d + 1;
    const n = ds.n_samples;
    const inv_n = 1.0 / @as(f64, @floatFromInt(n));

    if (grad_out) |g| {
        @memset(g, 0.0);
    }

    var ce_sum: f64 = 0.0;
    for (0..n) |i| {
        const xi = ds.x[i * d .. (i + 1) * d];
        var max_z: f64 = -1.0e300;
        for (0..k) |c| {
            const wc = params[c * stride .. c * stride + d];
            const bc = params[c * stride + d];
            var z: f64 = bc;
            for (0..d) |j| {
                z += wc[j] * xi[j];
            }
            logits_scratch[c] = z;
            if (z > max_z) max_z = z;
        }

        var sum_exp: f64 = 0.0;
        for (0..k) |c| {
            const e = @exp(logits_scratch[c] - max_z);
            logits_scratch[c] = e;
            sum_exp += e;
        }

        const yi: usize = ds.y[i];
        const inv_sum = 1.0 / sum_exp;
        const p_true = @max(logits_scratch[yi] * inv_sum, 1.0e-15);
        ce_sum -= @log(p_true);

        if (grad_out) |g| {
            for (0..k) |c| {
                const prob = logits_scratch[c] * inv_sum;
                const diff = (prob - (if (c == yi) @as(f64, 1.0) else @as(f64, 0.0))) * inv_n;
                const gc = g[c * stride .. (c + 1) * stride];
                for (0..d) |j| {
                    gc[j] += diff * xi[j];
                }
                gc[d] += diff;
            }
        }
    }

    var reg_sum: f64 = 0.0;
    for (0..k) |c| {
        const wc = params[c * stride .. c * stride + d];
        for (0..d) |j| {
            const w = wc[j];
            reg_sum += w * w;
            if (grad_out) |g| {
                g[c * stride + j] += l2_lambda * w;
            }
        }
    }

    return ce_sum * inv_n + 0.5 * l2_lambda * reg_sum;
}

pub fn evalAccuracy(ds: *const Dataset, params: []const f64) f64 {
    const k = ds.n_classes;
    const d = ds.n_features;
    const stride = d + 1;
    var correct: usize = 0;

    for (0..ds.n_samples) |i| {
        const xi = ds.x[i * d .. (i + 1) * d];
        var best_c: usize = 0;
        var best_z: f64 = -1.0e300;
        for (0..k) |c| {
            const wc = params[c * stride .. c * stride + d];
            var z: f64 = params[c * stride + d];
            for (0..d) |j| {
                z += wc[j] * xi[j];
            }
            if (z > best_z) {
                best_z = z;
                best_c = c;
            }
        }
        if (best_c == ds.y[i]) correct += 1;
    }

    return @as(f64, @floatFromInt(correct)) / @as(f64, @floatFromInt(ds.n_samples));
}
