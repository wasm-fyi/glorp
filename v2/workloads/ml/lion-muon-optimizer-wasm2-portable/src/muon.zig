const std = @import("std");
const mat = @import("matrix.zig");

pub const MuonConfig = struct {
    lr: f32 = 0.045,
    momentum: f32 = 0.92,
    weight_decay: f32 = 0.01,
    ns_steps: usize = 5,
    nesterov: bool = true,
};

pub const MuonWorkspace = struct {
    x: []f32,
    x_next: []f32,
    a: []f32,
    a2: []f32,
    b: []f32,
    ortho: []f32,
    gram: []f32,

    pub fn init(alloc: std.mem.Allocator, max_elems: usize, max_dim: usize) !MuonWorkspace {
        const max_sq = max_dim * max_dim;
        return .{
            .x = try alloc.alloc(f32, max_elems),
            .x_next = try alloc.alloc(f32, max_elems),
            .a = try alloc.alloc(f32, max_sq),
            .a2 = try alloc.alloc(f32, max_sq),
            .b = try alloc.alloc(f32, max_sq),
            .ortho = try alloc.alloc(f32, max_elems),
            .gram = try alloc.alloc(f32, max_sq),
        };
    }
};

/// 5-step quintic Newton-Schulz orthogonalization with Muon coefficients:
///   X_{k+1} = a * X_k + (b * A + c * A^2) * X_k, where A = X_k * X_k^T
fn newtonSchulz5(
    g_in: []const f32,
    rows: usize,
    cols: usize,
    ns_steps: usize,
    ws: *MuonWorkspace,
) []const f32 {
    const a_coef: f32 = 3.4445;
    const b_coef: f32 = -4.7750;
    const c_coef: f32 = 2.0315;

    const total = rows * cols;
    const transposed = rows > cols;
    const m = if (transposed) cols else rows;
    const k = if (transposed) rows else cols;

    if (transposed) {
        mat.transpose(g_in, ws.x[0..total], rows, cols);
    } else {
        @memcpy(ws.x[0..total], g_in[0..total]);
    }

    const norm = mat.frobeniusNorm(ws.x[0..total]) + 1e-7;
    const inv_norm: mat.Vec4 = @splat(1.0 / norm);
    var idx: usize = 0;
    while (idx + 4 <= total) : (idx += 4) {
        const vx: mat.Vec4 = ws.x[idx..][0..4].*;
        ws.x[idx..][0..4].* = vx * inv_norm;
    }
    while (idx < total) : (idx += 1) {
        ws.x[idx] /= norm;
    }

    const a_slice = ws.a[0 .. m * m];
    const a2_slice = ws.a2[0 .. m * m];
    const b_slice = ws.b[0 .. m * m];

    for (0..ns_steps) |_| {
        // A = X * X^T  [m x m]
        mat.gramAAT(ws.x[0..total], a_slice, m, k);
        // A^2 = A * A  [m x m]
        mat.gemmNN(a_slice, a_slice, a2_slice, m, m, m, 1.0, 0.0);
        // B = b * A + c * A^2
        const vb: mat.Vec4 = @splat(b_coef);
        const vc: mat.Vec4 = @splat(c_coef);
        var p: usize = 0;
        while (p + 4 <= m * m) : (p += 4) {
            const va: mat.Vec4 = a_slice[p..][0..4].*;
            const va2: mat.Vec4 = a2_slice[p..][0..4].*;
            b_slice[p..][0..4].* = va * vb + va2 * vc;
        }
        while (p < m * m) : (p += 1) {
            b_slice[p] = b_coef * a_slice[p] + c_coef * a2_slice[p];
        }
        // X_next = a * X + B * X
        @memcpy(ws.x_next[0..total], ws.x[0..total]);
        mat.gemmNN(b_slice, ws.x[0..total], ws.x_next[0..total], m, m, k, 1.0, a_coef);
        @memcpy(ws.x[0..total], ws.x_next[0..total]);
    }

    if (transposed) {
        mat.transpose(ws.x[0..total], ws.ortho[0..total], m, k);
        return ws.ortho[0..total];
    } else {
        @memcpy(ws.ortho[0..total], ws.x[0..total]);
        return ws.ortho[0..total];
    }
}

/// Applies Muon update to a 2D weight matrix [rows x cols] and returns orthogonality residual.
pub fn muonStep(
    weights: []f32,
    grads: []const f32,
    buf: []f32,
    rows: usize,
    cols: usize,
    cfg: MuonConfig,
    ws: *MuonWorkspace,
) f32 {
    const total = rows * cols;
    // Update Nesterov momentum buffer into ws.ortho temporarily as input to Newton-Schulz
    for (0..total) |i| {
        const b_val = cfg.momentum * buf[i] + grads[i];
        buf[i] = b_val;
        ws.ortho[i] = if (cfg.nesterov) (grads[i] + cfg.momentum * b_val) else b_val;
    }

    const ortho = newtonSchulz5(ws.ortho[0..total], rows, cols, cfg.ns_steps, ws);
    const ortho_err = mat.orthogonalityError(ortho, ws.gram, rows, cols);

    const aspect: f32 = if (rows > cols)
        @sqrt(@as(f32, @floatFromInt(rows)) / @as(f32, @floatFromInt(cols)))
    else
        1.0;
    const step_lr = cfg.lr * aspect;
    const decay_mul = 1.0 - cfg.lr * cfg.weight_decay;

    const v_decay: mat.Vec4 = @splat(decay_mul);
    const v_lr: mat.Vec4 = @splat(step_lr);
    var i: usize = 0;
    while (i + 4 <= total) : (i += 4) {
        const vw: mat.Vec4 = weights[i..][0..4].*;
        const vo: mat.Vec4 = ortho[i..][0..4].*;
        weights[i..][0..4].* = vw * v_decay - vo * v_lr;
    }
    while (i < total) : (i += 1) {
        weights[i] = weights[i] * decay_mul - step_lr * ortho[i];
    }

    return ortho_err;
}
