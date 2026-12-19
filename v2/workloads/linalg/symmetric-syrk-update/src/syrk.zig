const std = @import("std");

pub const TILE_M: usize = 16;
pub const TILE_K: usize = 16;

const Vec2 = @Vector(2, f64);

pub const PanelScratch = struct {
    a_panel: [TILE_M * TILE_K]f64 align(16) = undefined,
    b_panel: [TILE_M * TILE_K]f64 align(16) = undefined,
};

inline fn packPanel(
    src: []const f64,
    ld: usize,
    row0: usize,
    rows: usize,
    col0: usize,
    cols: usize,
    dst: []f64,
) void {
    @memset(dst[0 .. TILE_M * TILE_K], 0.0);
    for (0..rows) |r| {
        const src_row = src[(row0 + r) * ld + col0 ..][0..cols];
        const dst_row = dst[r * TILE_K ..][0..cols];
        @memcpy(dst_row, src_row);
    }
}

inline fn dotSimd16(a_row: []const f64, b_row: []const f64) f64 {
    var acc0: Vec2 = @splat(0.0);
    var acc1: Vec2 = @splat(0.0);
    comptime var k: usize = 0;
    inline while (k < TILE_K) : (k += 4) {
        const va0: Vec2 = a_row[k..][0..2].*;
        const vb0: Vec2 = b_row[k..][0..2].*;
        const va1: Vec2 = a_row[k + 2 ..][0..2].*;
        const vb1: Vec2 = b_row[k + 2 ..][0..2].*;
        acc0 += va0 * vb0;
        acc1 += va1 * vb1;
    }
    return @reduce(.Add, acc0 + acc1);
}

/// Computes lower-triangular C = alpha * A * A^T + beta * C using blocked symmetric tile scheduling.
/// A is row-major (n x k), C is row-major (n x n). Strictly leaves upper triangle (i < j) untouched.
pub fn syrkLowerBlocked(
    n: usize,
    k: usize,
    alpha: f64,
    a: []const f64,
    beta: f64,
    c: []f64,
    scratch: *PanelScratch,
) void {
    // Scale lower triangle of C by beta first
    if (beta == 0.0) {
        for (0..n) |i| {
            @memset(c[i * n .. i * n + i + 1], 0.0);
        }
    } else if (beta != 1.0) {
        const vbeta: Vec2 = @splat(beta);
        for (0..n) |i| {
            const row = c[i * n .. i * n + i + 1];
            var j: usize = 0;
            while (j + 2 <= row.len) : (j += 2) {
                const vc: Vec2 = row[j..][0..2].*;
                row[j..][0..2].* = vc * vbeta;
            }
            while (j < row.len) : (j += 1) {
                row[j] *= beta;
            }
        }
    }

    // Symmetric tile scheduler: iterate only lower-triangular tile pairs (ib >= jb)
    var ib: usize = 0;
    while (ib < n) : (ib += TILE_M) {
        const m_rows = @min(TILE_M, n - ib);

        var jb: usize = 0;
        while (jb <= ib) : (jb += TILE_M) {
            const n_cols = @min(TILE_M, n - jb);
            const is_diag_tile = (ib == jb);

            var kb: usize = 0;
            while (kb < k) : (kb += TILE_K) {
                const k_len = @min(TILE_K, k - kb);
                packPanel(a, k, ib, m_rows, kb, k_len, &scratch.a_panel);

                if (is_diag_tile) {
                    // Diagonal triangular tile: only update lower triangle (i >= j)
                    for (0..m_rows) |ii| {
                        const a_row = scratch.a_panel[ii * TILE_K ..][0..TILE_K];
                        const c_row = c[(ib + ii) * n + jb ..];
                        for (0..ii + 1) |jj| {
                            const b_row = scratch.a_panel[jj * TILE_K ..][0..TILE_K];
                            c_row[jj] += alpha * dotSimd16(a_row, b_row);
                        }
                    }
                } else {
                    // Off-diagonal lower tile: pack B panel and update full m_rows x n_cols block
                    packPanel(a, k, jb, n_cols, kb, k_len, &scratch.b_panel);
                    for (0..m_rows) |ii| {
                        const a_row = scratch.a_panel[ii * TILE_K ..][0..TILE_K];
                        const c_row = c[(ib + ii) * n + jb ..];
                        for (0..n_cols) |jj| {
                            const b_row = scratch.b_panel[jj * TILE_K ..][0..TILE_K];
                            c_row[jj] += alpha * dotSimd16(a_row, b_row);
                        }
                    }
                }
            }
        }
    }
}

pub fn frobeniusSqSimd(a: []const f64) f64 {
    var acc: Vec2 = @splat(0.0);
    var i: usize = 0;
    while (i + 2 <= a.len) : (i += 2) {
        const v: Vec2 = a[i..][0..2].*;
        acc += v * v;
    }
    var sum = @reduce(.Add, acc);
    while (i < a.len) : (i += 1) {
        sum += a[i] * a[i];
    }
    return sum;
}
