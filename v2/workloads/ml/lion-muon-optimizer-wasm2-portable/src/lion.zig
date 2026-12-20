const std = @import("std");
const mat = @import("matrix.zig");

pub const LionConfig = struct {
    lr: f32 = 0.008,
    beta1: f32 = 0.9,
    beta2: f32 = 0.99,
    weight_decay: f32 = 0.01,
};

/// Lion (EvoLved Sign Momentum) step over 1D/vector parameter tensors:
///   c = beta1 * m + (1 - beta1) * g
///   w = w - lr * (sign(c) + wd * w)
///   m = beta2 * m + (1 - beta2) * g
pub fn lionStep(
    weights: []f32,
    grads: []const f32,
    momentum: []f32,
    cfg: LionConfig,
) f32 {
    const one_m_b1 = 1.0 - cfg.beta1;
    const one_m_b2 = 1.0 - cfg.beta2;

    const vb1: mat.Vec4 = @splat(cfg.beta1);
    const v1mb1: mat.Vec4 = @splat(one_m_b1);
    const vb2: mat.Vec4 = @splat(cfg.beta2);
    const v1mb2: mat.Vec4 = @splat(one_m_b2);
    const vlr: mat.Vec4 = @splat(cfg.lr);
    const vwd: mat.Vec4 = @splat(cfg.weight_decay);
    const vzero: mat.Vec4 = @splat(0.0);
    const vone: mat.Vec4 = @splat(1.0);
    const vmone: mat.Vec4 = @splat(-1.0);

    var sign_energy: f32 = 0.0;
    var i: usize = 0;
    while (i + 4 <= weights.len) : (i += 4) {
        const vw: mat.Vec4 = weights[i..][0..4].*;
        const vg: mat.Vec4 = grads[i..][0..4].*;
        const vm: mat.Vec4 = momentum[i..][0..4].*;

        const c = vb1 * vm + v1mb1 * vg;
        const pos = c > vzero;
        const neg = c < vzero;
        const s_pos = @select(f32, pos, vone, vzero);
        const s_vec = @select(f32, neg, vmone, s_pos);

        const upd = s_vec + vwd * vw;
        weights[i..][0..4].* = vw - vlr * upd;
        momentum[i..][0..4].* = vb2 * vm + v1mb2 * vg;

        sign_energy += @abs(s_vec[0]) + @abs(s_vec[1]) + @abs(s_vec[2]) + @abs(s_vec[3]);
    }

    while (i < weights.len) : (i += 1) {
        const w = weights[i];
        const g = grads[i];
        const m = momentum[i];
        const c = cfg.beta1 * m + one_m_b1 * g;
        const s: f32 = if (c > 0.0) 1.0 else if (c < 0.0) -1.0 else 0.0;
        weights[i] = w - cfg.lr * (s + cfg.weight_decay * w);
        momentum[i] = cfg.beta2 * m + one_m_b2 * g;
        sign_energy += @abs(s);
    }

    return sign_energy / @as(f32, @floatFromInt(@max(weights.len, 1)));
}
