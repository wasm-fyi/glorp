const std = @import("std");

const Vec4 = @Vector(4, f64);

/// Stores log2(n+1) elimination levels of compacted odd/even tridiagonal equations.
pub const CrWorkspace = struct {
    /// Flattened storage per level for active equations (1-based indices at stride 2^level).
    /// Max n = 1023 -> max active count across all levels is <= 2048.
    a_lvl: []f64,
    b_lvl: []f64,
    c_lvl: []f64,
    d_lvl: []f64,
    lvl_offset: [12]usize,
    lvl_len: [12]usize,
    x: []f64,

    // Scratch contiguous arrays for SIMD-friendly vector elimination at each level
    a_left: []f64,
    b_left: []f64,
    c_left: []f64,
    d_left: []f64,
    a_mid: []f64,
    b_mid: []f64,
    c_mid: []f64,
    d_mid: []f64,
    a_right: []f64,
    b_right: []f64,
    c_right: []f64,
    d_right: []f64,

    pub fn init(allocator: std.mem.Allocator, max_n: usize) !CrWorkspace {
        const cap = max_n * 2 + 16;
        const half_cap = max_n + 8;
        return .{
            .a_lvl = try allocator.alloc(f64, cap),
            .b_lvl = try allocator.alloc(f64, cap),
            .c_lvl = try allocator.alloc(f64, cap),
            .d_lvl = try allocator.alloc(f64, cap),
            .lvl_offset = @splat(0),
            .lvl_len = @splat(0),
            .x = try allocator.alloc(f64, max_n + 2),
            .a_left = try allocator.alloc(f64, half_cap),
            .b_left = try allocator.alloc(f64, half_cap),
            .c_left = try allocator.alloc(f64, half_cap),
            .d_left = try allocator.alloc(f64, half_cap),
            .a_mid = try allocator.alloc(f64, half_cap),
            .b_mid = try allocator.alloc(f64, half_cap),
            .c_mid = try allocator.alloc(f64, half_cap),
            .d_mid = try allocator.alloc(f64, half_cap),
            .a_right = try allocator.alloc(f64, half_cap),
            .b_right = try allocator.alloc(f64, half_cap),
            .c_right = try allocator.alloc(f64, half_cap),
            .d_right = try allocator.alloc(f64, half_cap),
        };
    }
};

/// Solves a tridiagonal system T * x = d of size n = (1 << levels) - 1
/// using parallel odd-even cyclic reduction with SIMD vector elimination.
/// Input arrays a, b, c, d have length n (0-based, with a[0] = 0, c[n-1] = 0).
pub fn solveCyclicReduction(
    ws: *CrWorkspace,
    a: []const f64,
    b: []const f64,
    c: []const f64,
    d: []const f64,
    levels: u5,
) []const f64 {
    const n: usize = (@as(usize, 1) << levels) - 1;

    // Level 0 stores all n equations contiguously
    ws.lvl_offset[0] = 0;
    ws.lvl_len[0] = n;
    @memcpy(ws.a_lvl[0..n], a[0..n]);
    @memcpy(ws.b_lvl[0..n], b[0..n]);
    @memcpy(ws.c_lvl[0..n], c[0..n]);
    @memcpy(ws.d_lvl[0..n], d[0..n]);

    // Forward reduction across log2(n+1) - 1 levels
    var lvl: usize = 0;
    while (lvl + 1 < levels) : (lvl += 1) {
        const cur_off = ws.lvl_offset[lvl];
        const cur_len = ws.lvl_len[lvl];
        const next_off = cur_off + cur_len;
        const next_len = (cur_len - 1) / 2;

        ws.lvl_offset[lvl + 1] = next_off;
        ws.lvl_len[lvl + 1] = next_len;

        // Gather odd-indexed neighbors (indices 0, 2, 4, ...) and mid equations (1, 3, 5, ...)
        for (0..next_len) |j| {
            const left_idx = cur_off + 2 * j;
            const mid_idx = cur_off + 2 * j + 1;
            const right_idx = cur_off + 2 * j + 2;

            ws.a_left[j] = ws.a_lvl[left_idx];
            ws.b_left[j] = ws.b_lvl[left_idx];
            ws.c_left[j] = ws.c_lvl[left_idx];
            ws.d_left[j] = ws.d_lvl[left_idx];

            ws.a_mid[j] = ws.a_lvl[mid_idx];
            ws.b_mid[j] = ws.b_lvl[mid_idx];
            ws.c_mid[j] = ws.c_lvl[mid_idx];
            ws.d_mid[j] = ws.d_lvl[mid_idx];

            ws.a_right[j] = ws.a_lvl[right_idx];
            ws.b_right[j] = ws.b_lvl[right_idx];
            ws.c_right[j] = ws.c_lvl[right_idx];
            ws.d_right[j] = ws.d_lvl[right_idx];
        }

        // Vectorized 4-wide cyclic reduction step
        var j: usize = 0;
        while (j + 4 <= next_len) : (j += 4) {
            const al: Vec4 = ws.a_left[j..][0..4].*;
            const bl: Vec4 = ws.b_left[j..][0..4].*;
            const cl: Vec4 = ws.c_left[j..][0..4].*;
            const dl: Vec4 = ws.d_left[j..][0..4].*;

            const am: Vec4 = ws.a_mid[j..][0..4].*;
            const bm: Vec4 = ws.b_mid[j..][0..4].*;
            const cm: Vec4 = ws.c_mid[j..][0..4].*;
            const dm: Vec4 = ws.d_mid[j..][0..4].*;

            const ar: Vec4 = ws.a_right[j..][0..4].*;
            const br: Vec4 = ws.b_right[j..][0..4].*;
            const cr: Vec4 = ws.c_right[j..][0..4].*;
            const dr: Vec4 = ws.d_right[j..][0..4].*;

            const alpha = -am / bl;
            const gamma = -cm / br;

            const a_new = alpha * al;
            const c_new = gamma * cr;
            const b_new = @mulAdd(Vec4, alpha, cl, @mulAdd(Vec4, gamma, ar, bm));
            const d_new = @mulAdd(Vec4, alpha, dl, @mulAdd(Vec4, gamma, dr, dm));

            ws.a_lvl[next_off + j ..][0..4].* = a_new;
            ws.b_lvl[next_off + j ..][0..4].* = b_new;
            ws.c_lvl[next_off + j ..][0..4].* = c_new;
            ws.d_lvl[next_off + j ..][0..4].* = d_new;
        }
        while (j < next_len) : (j += 1) {
            const alpha = -ws.a_mid[j] / ws.b_left[j];
            const gamma = -ws.c_mid[j] / ws.b_right[j];
            ws.a_lvl[next_off + j] = alpha * ws.a_left[j];
            ws.c_lvl[next_off + j] = gamma * ws.c_right[j];
            ws.b_lvl[next_off + j] = ws.b_mid[j] + alpha * ws.c_left[j] + gamma * ws.a_right[j];
            ws.d_lvl[next_off + j] = ws.d_mid[j] + alpha * ws.d_left[j] + gamma * ws.d_right[j];
        }
    }

    // Zero boundary conditions at x[0] and x[n+1] (1-based indexing in ws.x)
    @memset(ws.x[0 .. n + 2], 0.0);

    // Solve center unknown at deepest level
    const top = levels - 1;
    const top_off = ws.lvl_offset[top];
    const center_idx: usize = @as(usize, 1) << top;
    ws.x[center_idx] = ws.d_lvl[top_off] / ws.b_lvl[top_off];

    // Backward substitution from level (levels - 2) down to 0
    var back: isize = @as(isize, levels) - 2;
    while (back >= 0) : (back -= 1) {
        const l: usize = @intCast(back);
        const off = ws.lvl_offset[l];
        const len = ws.lvl_len[l];
        const step: usize = @as(usize, 1) << @intCast(l);

        // At level l, local equation k corresponds to 1-based global index (k + 1) * step.
        // Even k (0, 2, 4, ...) are the newly solved unknowns; odd k are already known.
        var k: usize = 0;
        while (k < len) : (k += 2) {
            const g_idx = (k + 1) * step;
            const rhs = ws.d_lvl[off + k] -
                ws.a_lvl[off + k] * ws.x[g_idx - step] -
                ws.c_lvl[off + k] * ws.x[g_idx + step];
            ws.x[g_idx] = rhs / ws.b_lvl[off + k];
        }
    }

    return ws.x[1 .. n + 1];
}

pub fn maxRelResidual(
    a: []const f64,
    b: []const f64,
    c: []const f64,
    d: []const f64,
    x: []const f64,
) f64 {
    const n = x.len;
    var max_err: f64 = 0.0;
    var max_rhs: f64 = 1e-12;
    for (0..n) |i| {
        var ax = b[i] * x[i];
        if (i > 0) ax += a[i] * x[i - 1];
        if (i + 1 < n) ax += c[i] * x[i + 1];
        const err = @abs(ax - d[i]);
        if (err > max_err) max_err = err;
        const da = @abs(d[i]);
        if (da > max_rhs) max_rhs = da;
    }
    return max_err / max_rhs;
}
