const std = @import("std");

const Vec2 = @Vector(2, f64);

pub fn matMul(a: []const f64, b: []const f64, c: []f64, n: usize) void {
    @memset(c[0 .. n * n], 0.0);
    for (0..n) |i| {
        const a_row = a[i * n .. (i + 1) * n];
        const c_row = c[i * n .. (i + 1) * n];
        for (0..n) |k| {
            const aik_v: Vec2 = @splat(a_row[k]);
            const b_row = b[k * n .. (k + 1) * n];
            var j: usize = 0;
            while (j + 1 < n) : (j += 2) {
                const bv: Vec2 = .{ b_row[j], b_row[j + 1] };
                const cv: Vec2 = .{ c_row[j], c_row[j + 1] };
                const prod = cv + aik_v * bv;
                c_row[j] = prod[0];
                c_row[j + 1] = prod[1];
            }
            if (j < n) {
                c_row[j] += a_row[k] * b_row[j];
            }
        }
    }
}

pub fn frobeniusNorm(a: []const f64) f64 {
    var acc: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 1 < a.len) : (i += 2) {
        const v: Vec2 = .{ a[i], a[i + 1] };
        acc += v * v;
    }
    var s = acc[0] + acc[1];
    if (i < a.len) {
        s += a[i] * a[i];
    }
    return @sqrt(s);
}

pub fn frobeniusDiffNorm(a: []const f64, b: []const f64) f64 {
    var acc: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 1 < a.len) : (i += 2) {
        const va: Vec2 = .{ a[i], a[i + 1] };
        const vb: Vec2 = .{ b[i], b[i + 1] };
        const d = va - vb;
        acc += d * d;
    }
    var s = acc[0] + acc[1];
    if (i < a.len) {
        const d = a[i] - b[i];
        s += d * d;
    }
    return @sqrt(s);
}

/// Computes matrix inverse A^{-1} -> inv_out using partial-pivoted LU decomposition,
/// and returns sum(ln(|U_ii|)) (log absolute determinant) without overflow/underflow.
pub fn invertMatrixWithLogDet(
    alloc: std.mem.Allocator,
    a: []const f64,
    inv_out: []f64,
    n: usize,
) !f64 {
    const lu = try alloc.alloc(f64, n * n);
    defer alloc.free(lu);
    @memcpy(lu, a[0 .. n * n]);

    const piv = try alloc.alloc(usize, n);
    defer alloc.free(piv);
    for (0..n) |i| piv[i] = i;

    var log_abs_det: f64 = 0.0;

    for (0..n) |k| {
        var max_row = k;
        var max_val = @abs(lu[k * n + k]);
        for ((k + 1)..n) |i| {
            const v = @abs(lu[i * n + k]);
            if (v > max_val) {
                max_val = v;
                max_row = i;
            }
        }
        if (max_val < 1e-18) {
            return error.SingularMatrix;
        }
        if (max_row != k) {
            const row_k = lu[k * n .. (k + 1) * n];
            const row_m = lu[max_row * n .. (max_row + 1) * n];
            for (0..n) |j| {
                const tmp = row_k[j];
                row_k[j] = row_m[j];
                row_m[j] = tmp;
            }
            const tmp_p = piv[k];
            piv[k] = piv[max_row];
            piv[max_row] = tmp_p;
        }

        const diag = lu[k * n + k];
        log_abs_det += @log(@abs(diag));
        const inv_diag = 1.0 / diag;

        for ((k + 1)..n) |i| {
            const factor = lu[i * n + k] * inv_diag;
            lu[i * n + k] = factor;
            const fv: Vec2 = @splat(factor);
            const row_i = lu[i * n .. (i + 1) * n];
            const row_k = lu[k * n .. (k + 1) * n];
            var j: usize = k + 1;
            while (j + 1 < n) : (j += 2) {
                const ri: Vec2 = .{ row_i[j], row_i[j + 1] };
                const rk: Vec2 = .{ row_k[j], row_k[j + 1] };
                const upd = ri - fv * rk;
                row_i[j] = upd[0];
                row_i[j + 1] = upd[1];
            }
            if (j < n) {
                row_i[j] -= factor * row_k[j];
            }
        }
    }

    // Solve A * X = I column by column using pivoted L and U
    const col = try alloc.alloc(f64, n);
    defer alloc.free(col);

    for (0..n) |rhs_col| {
        for (0..n) |i| {
            col[i] = if (piv[i] == rhs_col) 1.0 else 0.0;
        }
        // Forward substitution L * y = P * e_col
        for (0..n) |i| {
            var s = col[i];
            for (0..i) |j| {
                s -= lu[i * n + j] * col[j];
            }
            col[i] = s;
        }
        // Backward substitution U * x = y
        var i_rev: usize = n;
        while (i_rev > 0) {
            i_rev -= 1;
            var s = col[i_rev];
            for ((i_rev + 1)..n) |j| {
                s -= lu[i_rev * n + j] * col[j];
            }
            const x_val = s / lu[i_rev * n + i_rev];
            col[i_rev] = x_val;
            inv_out[i_rev * n + rhs_col] = x_val;
        }
    }

    return log_abs_det;
}
