const std = @import("std");

pub const F64x2 = @Vector(2, f64);

pub inline fn vecDot(a: []const f64, b: []const f64) f64 {
    var acc: F64x2 = @splat(0.0);
    var i: usize = 0;
    const n = a.len;
    while (i + 1 < n) : (i += 2) {
        const va: F64x2 = .{ a[i], a[i + 1] };
        const vb: F64x2 = .{ b[i], b[i + 1] };
        acc += va * vb;
    }
    var sum = acc[0] + acc[1];
    if (i < n) sum += a[i] * b[i];
    return sum;
}

pub inline fn vecSum(a: []const f64) f64 {
    var acc: F64x2 = @splat(0.0);
    var i: usize = 0;
    const n = a.len;
    while (i + 1 < n) : (i += 2) {
        const va: F64x2 = .{ a[i], a[i + 1] };
        acc += va;
    }
    var sum = acc[0] + acc[1];
    if (i < n) sum += a[i];
    return sum;
}

pub inline fn vecNorm2(a: []const f64) f64 {
    return @sqrt(vecDot(a, a));
}

pub inline fn vecScale(a: []f64, s: f64) void {
    const vs: F64x2 = @splat(s);
    var i: usize = 0;
    const n = a.len;
    while (i + 1 < n) : (i += 2) {
        const va: F64x2 = .{ a[i], a[i + 1] };
        const r = va * vs;
        a[i] = r[0];
        a[i + 1] = r[1];
    }
    if (i < n) a[i] *= s;
}

pub inline fn vecAxpy(y: []f64, alpha: f64, x: []const f64) void {
    const va: F64x2 = @splat(alpha);
    var i: usize = 0;
    const n = y.len;
    while (i + 1 < n) : (i += 2) {
        const vy: F64x2 = .{ y[i], y[i + 1] };
        const vx: F64x2 = .{ x[i], x[i + 1] };
        const r = vy + va * vx;
        y[i] = r[0];
        y[i + 1] = r[1];
    }
    if (i < n) y[i] += alpha * x[i];
}

/// dst[i] = max(eps, dst[i] + scale * num[i]) using f64x2 SIMD @max.
pub inline fn vecUpdateClamp(dst: []f64, num: []const f64, scale: f64, eps: f64) void {
    const vs: F64x2 = @splat(scale);
    const ve: F64x2 = @splat(eps);
    var i: usize = 0;
    const n = dst.len;
    while (i + 1 < n) : (i += 2) {
        const vd: F64x2 = .{ dst[i], dst[i + 1] };
        const vn: F64x2 = .{ num[i], num[i + 1] };
        const cand = vd + vs * vn;
        const clamped = @max(ve, cand);
        dst[i] = clamped[0];
        dst[i + 1] = clamped[1];
    }
    if (i < n) {
        const cand = dst[i] + scale * num[i];
        dst[i] = if (cand > eps) cand else eps;
    }
}

/// Computes Frobenius norm ||V - W^T * H||_F where W_T is r x m, H is r x n, V is m x n.
pub fn frobeniusReconstructionError(
    v: []const f64,
    w_t: []const f64,
    h: []const f64,
    m: usize,
    n: usize,
    r: usize,
    scratch_row: []f64,
) f64 {
    var err_sq: f64 = 0.0;
    for (0..m) |i| {
        @memset(scratch_row, 0.0);
        for (0..r) |k| {
            vecAxpy(scratch_row, w_t[k * m + i], h[k * n ..][0..n]);
        }
        const v_row = v[i * n ..][0..n];
        var acc: F64x2 = @splat(0.0);
        var j: usize = 0;
        while (j + 1 < n) : (j += 2) {
            const d: F64x2 = .{ v_row[j] - scratch_row[j], v_row[j + 1] - scratch_row[j + 1] };
            acc += d * d;
        }
        err_sq += acc[0] + acc[1];
        if (j < n) {
            const d = v_row[j] - scratch_row[j];
            err_sq += d * d;
        }
    }
    return @sqrt(err_sq);
}
