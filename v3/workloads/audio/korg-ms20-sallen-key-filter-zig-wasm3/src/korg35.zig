const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub const FilterPairOut = struct {
    lp: Vec4,
    hp: Vec4,
    nr_iters: u32,
};

/// Fast deterministic rational tanh approximation for anti-parallel diode saturation:
/// tanh_approx(x) = x * (27 + x^2) / (27 + 9 * x^2), clamped to [-1, 1], with exact derivative.
inline fn diodeClipVec(u: Vec4) struct { val: Vec4, deriv: Vec4 } {
    const vd: Vec4 = @splat(0.75);
    const inv_vd: Vec4 = @splat(1.0 / 0.75);
    const bias: Vec4 = @splat(0.06); // Slight asymmetric diode mismatch for even harmonics

    const x = (u + bias) * inv_vd;
    const x_clamped = std.math.clamp(x, @as(Vec4, @splat(-3.0)), @as(Vec4, @splat(3.0)));
    const x2 = x_clamped * x_clamped;

    const c27: Vec4 = @splat(27.0);
    const c9: Vec4 = @splat(9.0);
    const num = x_clamped * (c27 + x2);
    const den = c27 + c9 * x2;
    const t = num / den;

    // d/dx [x(27+x^2)/(27+9x^2)] = (729 - 162x^2 + 9x^4) / (27+9x^2)^2
    // Notice for |x| >= 3, clamped derivative is 0, while inside (-3, 3) derivative is in (0, 1].
    const c1: Vec4 = @splat(1.0);
    const sech2 = @max(@as(Vec4, @splat(0.0)), c1 - t * t);
    const bias_off: Vec4 = @splat(0.05989); // ~ 0.75 * tanh(0.06/0.75)
    return .{
        .val = vd * t - bias_off,
        .deriv = sech2,
    };
}

/// Pure polynomial tan(x) for x in [0, 1.35] so zero host math imports are needed.
pub fn tanApprox(x: f32) f32 {
    const x2 = x * x;
    const sin_x = x * (1.0 + x2 * (-0.16666667 + x2 * (0.008333334 - x2 * 0.0001984127)));
    const cos_x = 1.0 + x2 * (-0.5 + x2 * (0.041666667 - x2 * 0.0013888889));
    return sin_x / @max(cos_x, 0.05);
}

/// 4-voice SIMD ZDF-TPT Korg-35 Sallen-Key resonant HPF + LPF cascade with implicit Newton-Raphson diode limiter.
pub const KorgMs20DualFilter = struct {
    // Lowpass 2-pole integrator states
    lp_z1: Vec4,
    lp_z2: Vec4,
    lp_u_guess: Vec4,

    // Highpass 2-pole integrator states
    hp_z1: Vec4,
    hp_z2: Vec4,
    hp_u_guess: Vec4,

    pub fn init() KorgMs20DualFilter {
        const zero: Vec4 = @splat(0.0);
        return .{
            .lp_z1 = zero,
            .lp_z2 = zero,
            .lp_u_guess = zero,
            .hp_z1 = zero,
            .hp_z2 = zero,
            .hp_u_guess = zero,
        };
    }

    /// Implicit Newton-Raphson Sallen-Key LPF step:
    ///   y1 = G * (x + k * D(y1 - y2)) + z1
    ///   y2 = G * y1 + z2
    ///   u  = y1 - y2 = (1 - G) * y1 - z2
    fn stepSallenKeyLPF(self: *KorgMs20DualFilter, x: Vec4, g_coef: Vec4, res_k: Vec4) struct { out: Vec4, iters: u32 } {
        const one: Vec4 = @splat(1.0);
        const big_g = g_coef / (one + g_coef);
        const one_minus_g = one - big_g;
        const gg = one_minus_g * big_g;

        var u = self.lp_u_guess;
        var y1: Vec4 = @splat(0.0);
        var iters: u32 = 0;

        while (iters < 6) : (iters += 1) {
            const clip = diodeClipVec(u);
            y1 = big_g * (x + res_k * clip.val) + self.lp_z1;
            const f_u = u - (one_minus_g * y1 - self.lp_z2);
            const df_du = one - gg * res_k * clip.deriv;
            const step = f_u / @max(df_du, @as(Vec4, @splat(0.05)));
            u -= step;
            const max_err = @reduce(.Max, @abs(step));
            if (max_err < 1e-5) {
                iters += 1;
                break;
            }
        }

        const clip_final = diodeClipVec(u);
        y1 = big_g * (x + res_k * clip_final.val) + self.lp_z1;
        const y2 = big_g * y1 + self.lp_z2;

        // Trapezoidal integrator state updates: z_next = 2*y - z
        const two: Vec4 = @splat(2.0);
        self.lp_z1 = two * y1 - self.lp_z1;
        self.lp_z2 = two * y2 - self.lp_z2;
        self.lp_u_guess = u;
        return .{ .out = y2, .iters = iters };
    }

    /// Implicit Newton-Raphson Sallen-Key HPF step (dual MS-20 resonant highpass before LPF):
    ///   hp1 = x - lp1,  lp1 = G * x + z1
    ///   Using feedback from diode-clipped bandpass node:
    ///   y1_hp = (x + k * D(u) - z1) / (1 + g)
    ///   y2_hp = (y1_hp - z2) / (1 + g)
    fn stepSallenKeyHPF(self: *KorgMs20DualFilter, x: Vec4, g_coef: Vec4, res_k: Vec4) struct { out: Vec4, iters: u32 } {
        const one: Vec4 = @splat(1.0);
        const inv_1pg = one / (one + g_coef);
        const big_g = g_coef * inv_1pg;

        var u = self.hp_u_guess;
        var y1_hp: Vec4 = @splat(0.0);
        var y2_hp: Vec4 = @splat(0.0);
        var iters: u32 = 0;

        while (iters < 6) : (iters += 1) {
            const clip = diodeClipVec(u);
            y1_hp = (x + res_k * clip.val - self.hp_z1) * inv_1pg;
            const lp_of_hp1 = y1_hp * big_g + self.hp_z2;
            y2_hp = y1_hp - lp_of_hp1;
            const bp_node = lp_of_hp1; // Sallen-Key HPF feedback taps the intermediate node
            const f_u = u - bp_node;
            // d(bp_node)/du = big_g * inv_1pg * res_k * clip.deriv
            const df_du = one - big_g * inv_1pg * res_k * clip.deriv;
            const step = f_u / @max(df_du, @as(Vec4, @splat(0.05)));
            u -= step;
            const max_err = @reduce(.Max, @abs(step));
            if (max_err < 1e-5) {
                iters += 1;
                break;
            }
        }

        const clip_final = diodeClipVec(u);
        y1_hp = (x + res_k * clip_final.val - self.hp_z1) * inv_1pg;
        const lp1 = (x + res_k * clip_final.val) - y1_hp;
        const lp2 = y1_hp * big_g + self.hp_z2;
        y2_hp = y1_hp - lp2;

        const two: Vec4 = @splat(2.0);
        self.hp_z1 = two * lp1 - self.hp_z1;
        self.hp_z2 = two * lp2 - self.hp_z2;
        self.hp_u_guess = u;
        return .{ .out = y2_hp, .iters = iters };
    }

    pub noinline fn processOversampled2x(
        self: *KorgMs20DualFilter,
        x_prev: Vec4,
        x_curr: Vec4,
        g_hp: Vec4,
        k_hp: Vec4,
        g_lp: Vec4,
        k_lp: Vec4,
    ) FilterPairOut {
        const half: Vec4 = @splat(0.5);
        const x_mid = (x_prev + x_curr) * half;

        // Sub-step 1 (midpoint)
        const h1 = self.stepSallenKeyHPF(x_mid, g_hp, k_hp);
        const l1 = self.stepSallenKeyLPF(h1.out, g_lp, k_lp);

        // Sub-step 2 (endpoint)
        const h2 = self.stepSallenKeyHPF(x_curr, g_hp, k_hp);
        const l2 = self.stepSallenKeyLPF(h2.out, g_lp, k_lp);

        return .{
            .lp = l2.out,
            .hp = h2.out,
            .nr_iters = h1.iters + l1.iters + h2.iters + l2.iters,
        };
    }
};
