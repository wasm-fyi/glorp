const types = @import("types.zig");

const GAMMA = types.GAMMA;
const INV_GAMMA_M1 = types.INV_GAMMA_M1;
const RHO_FLOOR = types.RHO_FLOOR;
const P_FLOOR = types.P_FLOOR;

const State1D = struct {
    rho: f64,
    vn: f64,
    vt1: f64,
    vt2: f64,
    p: f64,
    bt1: f64,
    bt2: f64,
};

const Flux1D = struct {
    rho: f64,
    mn: f64,
    mt1: f64,
    mt2: f64,
    e: f64,
    bt1: f64,
    bt2: f64,
};

inline fn fastMagnetosonic(s: State1D, bn: f64) f64 {
    const inv_rho = 1.0 / s.rho;
    const a2 = GAMMA * s.p * inv_rho;
    const b2 = bn * bn + s.bt1 * s.bt1 + s.bt2 * s.bt2;
    const ca2 = b2 * inv_rho;
    const can2 = (bn * bn) * inv_rho;
    const sum = a2 + ca2;
    const disc = @max(0.0, sum * sum - 4.0 * a2 * can2);
    return @sqrt(0.5 * (sum + @sqrt(disc)));
}

inline fn totalEnergy(s: State1D, bn: f64) f64 {
    const ke = 0.5 * s.rho * (s.vn * s.vn + s.vt1 * s.vt1 + s.vt2 * s.vt2);
    const me = 0.5 * (bn * bn + s.bt1 * s.bt1 + s.bt2 * s.bt2);
    return s.p * INV_GAMMA_M1 + ke + me;
}

inline fn physicalFlux(s: State1D, bn: f64, e: f64, pt: f64) Flux1D {
    const vb = s.vn * bn + s.vt1 * s.bt1 + s.vt2 * s.bt2;
    return .{
        .rho = s.rho * s.vn,
        .mn = s.rho * s.vn * s.vn + pt - bn * bn,
        .mt1 = s.rho * s.vn * s.vt1 - bn * s.bt1,
        .mt2 = s.rho * s.vn * s.vt2 - bn * s.bt2,
        .e = (e + pt) * s.vn - bn * vb,
        .bt1 = s.vn * s.bt1 - bn * s.vt1,
        .bt2 = s.vn * s.bt2 - bn * s.vt2,
    };
}

/// Miyoshi & Kusano (2005) 5-wave HLLD approximate Riemann solver for Ideal MHD.
fn solveHLLD1D(wl_in: State1D, wr_in: State1D, bn: f64) Flux1D {
    const wl = State1D{
        .rho = @max(wl_in.rho, RHO_FLOOR),
        .vn = wl_in.vn,
        .vt1 = wl_in.vt1,
        .vt2 = wl_in.vt2,
        .p = @max(wl_in.p, P_FLOOR),
        .bt1 = wl_in.bt1,
        .bt2 = wl_in.bt2,
    };
    const wr = State1D{
        .rho = @max(wr_in.rho, RHO_FLOOR),
        .vn = wr_in.vn,
        .vt1 = wr_in.vt1,
        .vt2 = wr_in.vt2,
        .p = @max(wr_in.p, P_FLOOR),
        .bt1 = wr_in.bt1,
        .bt2 = wr_in.bt2,
    };

    const bn2 = bn * bn;
    const ptl = wl.p + 0.5 * (bn2 + wl.bt1 * wl.bt1 + wl.bt2 * wl.bt2);
    const ptr = wr.p + 0.5 * (bn2 + wr.bt1 * wr.bt1 + wr.bt2 * wr.bt2);
    const el = totalEnergy(wl, bn);
    const er = totalEnergy(wr, bn);

    const fl = physicalFlux(wl, bn, el, ptl);
    const fr = physicalFlux(wr, bn, er, ptr);

    const cfl = fastMagnetosonic(wl, bn);
    const cfr = fastMagnetosonic(wr, bn);
    const cf_max = @max(cfl, cfr);

    const sl = @min(wl.vn, wr.vn) - cf_max;
    const sr = @max(wl.vn, wr.vn) + cf_max;

    if (sl >= 0.0) return fl;
    if (sr <= 0.0) return fr;

    const sl_vl = sl - wl.vn;
    const sr_vr = sr - wr.vn;
    const rl_sl = wl.rho * sl_vl;
    const rr_sr = wr.rho * sr_vr;
    const inv_denom_m = 1.0 / (rr_sr - rl_sl);

    const sm = (rr_sr * wr.vn - rl_sl * wl.vn - ptr + ptl) * inv_denom_m;
    const pt_star = (rr_sr * ptl - rl_sl * ptr + rl_sl * rr_sr * (wr.vn - wl.vn)) * inv_denom_m;

    // Single-star densities
    const sl_sm = sl - sm;
    const sr_sm = sr - sm;
    const rho_ls = @max(rl_sl / sl_sm, RHO_FLOOR);
    const rho_rs = @max(rr_sr / sr_sm, RHO_FLOOR);

    const eps_deg = 1.0e-10 * @max(1.0, @abs(pt_star));

    // Left single-star transverse state
    const denom_l = rl_sl * sl_sm - bn2;
    var vt1_ls = wl.vt1;
    var vt2_ls = wl.vt2;
    var bt1_ls = wl.bt1;
    var bt2_ls = wl.bt2;
    if (@abs(denom_l) > eps_deg) {
        const inv_dl = 1.0 / denom_l;
        const sm_vl = sm - wl.vn;
        const num_b = rl_sl * sl_vl - bn2;
        vt1_ls = wl.vt1 - bn * wl.bt1 * sm_vl * inv_dl;
        vt2_ls = wl.vt2 - bn * wl.bt2 * sm_vl * inv_dl;
        bt1_ls = wl.bt1 * num_b * inv_dl;
        bt2_ls = wl.bt2 * num_b * inv_dl;
    }

    // Right single-star transverse state
    const denom_r = rr_sr * sr_sm - bn2;
    var vt1_rs = wr.vt1;
    var vt2_rs = wr.vt2;
    var bt1_rs = wr.bt1;
    var bt2_rs = wr.bt2;
    if (@abs(denom_r) > eps_deg) {
        const inv_dr = 1.0 / denom_r;
        const sm_vr = sm - wr.vn;
        const num_b = rr_sr * sr_vr - bn2;
        vt1_rs = wr.vt1 - bn * wr.bt1 * sm_vr * inv_dr;
        vt2_rs = wr.vt2 - bn * wr.bt2 * sm_vr * inv_dr;
        bt1_rs = wr.bt1 * num_b * inv_dr;
        bt2_rs = wr.bt2 * num_b * inv_dr;
    }

    const vbl = wl.vn * bn + wl.vt1 * wl.bt1 + wl.vt2 * wl.bt2;
    const vbr = wr.vn * bn + wr.vt1 * wr.bt1 + wr.vt2 * wr.bt2;
    const vbl_s = sm * bn + vt1_ls * bt1_ls + vt2_ls * bt2_ls;
    const vbr_s = sm * bn + vt1_rs * bt1_rs + vt2_rs * bt2_rs;

    const e_ls = (sl_vl * el - ptl * wl.vn + pt_star * sm + bn * (vbl - vbl_s)) / sl_sm;
    const e_rs = (sr_vr * er - ptr * wr.vn + pt_star * sm + bn * (vbr - vbr_s)) / sr_sm;

    // Degenerate Bn ~ 0: Alfven waves coincide with contact wave (reduces cleanly to HLLC)
    if (@abs(bn) <= 1.0e-10) {
        if (sm >= 0.0) {
            return .{
                .rho = fl.rho + sl * (rho_ls - wl.rho),
                .mn = fl.mn + sl * (rho_ls * sm - wl.rho * wl.vn),
                .mt1 = fl.mt1 + sl * (rho_ls * vt1_ls - wl.rho * wl.vt1),
                .mt2 = fl.mt2 + sl * (rho_ls * vt2_ls - wl.rho * wl.vt2),
                .e = fl.e + sl * (e_ls - el),
                .bt1 = fl.bt1 + sl * (bt1_ls - wl.bt1),
                .bt2 = fl.bt2 + sl * (bt2_ls - wl.bt2),
            };
        } else {
            return .{
                .rho = fr.rho + sr * (rho_rs - wr.rho),
                .mn = fr.mn + sr * (rho_rs * sm - wr.rho * wr.vn),
                .mt1 = fr.mt1 + sr * (rho_rs * vt1_rs - wr.rho * wr.vt1),
                .mt2 = fr.mt2 + sr * (rho_rs * vt2_rs - wr.rho * wr.vt2),
                .e = fr.e + sr * (e_rs - er),
                .bt1 = fr.bt1 + sr * (bt1_rs - wr.bt1),
                .bt2 = fr.bt2 + sr * (bt2_rs - wr.bt2),
            };
        }
    }

    const sqrt_rl = @sqrt(rho_ls);
    const sqrt_rr = @sqrt(rho_rs);
    const abs_bn = @abs(bn);
    const sl_s = sm - abs_bn / sqrt_rl;
    const sr_s = sm + abs_bn / sqrt_rr;

    if (sl_s >= 0.0) {
        return .{
            .rho = fl.rho + sl * (rho_ls - wl.rho),
            .mn = fl.mn + sl * (rho_ls * sm - wl.rho * wl.vn),
            .mt1 = fl.mt1 + sl * (rho_ls * vt1_ls - wl.rho * wl.vt1),
            .mt2 = fl.mt2 + sl * (rho_ls * vt2_ls - wl.rho * wl.vt2),
            .e = fl.e + sl * (e_ls - el),
            .bt1 = fl.bt1 + sl * (bt1_ls - wl.bt1),
            .bt2 = fl.bt2 + sl * (bt2_ls - wl.bt2),
        };
    }

    if (sr_s <= 0.0) {
        return .{
            .rho = fr.rho + sr * (rho_rs - wr.rho),
            .mn = fr.mn + sr * (rho_rs * sm - wr.rho * wr.vn),
            .mt1 = fr.mt1 + sr * (rho_rs * vt1_rs - wr.rho * wr.vt1),
            .mt2 = fr.mt2 + sr * (rho_rs * vt2_rs - wr.rho * wr.vt2),
            .e = fr.e + sr * (e_rs - er),
            .bt1 = fr.bt1 + sr * (bt1_rs - wr.bt1),
            .bt2 = fr.bt2 + sr * (bt2_rs - wr.bt2),
        };
    }

    // Double-star states across rotational Alfven discontinuities
    const inv_s = 1.0 / (sqrt_rl + sqrt_rr);
    const sgn_bn: f64 = if (bn >= 0.0) 1.0 else -1.0;

    const vt1_ss = (sqrt_rl * vt1_ls + sqrt_rr * vt1_rs + (bt1_rs - bt1_ls) * sgn_bn) * inv_s;
    const vt2_ss = (sqrt_rl * vt2_ls + sqrt_rr * vt2_rs + (bt2_rs - bt2_ls) * sgn_bn) * inv_s;
    const bt1_ss = (sqrt_rl * bt1_rs + sqrt_rr * bt1_ls + sqrt_rl * sqrt_rr * (vt1_rs - vt1_ls) * sgn_bn) * inv_s;
    const bt2_ss = (sqrt_rl * bt2_rs + sqrt_rr * bt2_ls + sqrt_rl * sqrt_rr * (vt2_rs - vt2_ls) * sgn_bn) * inv_s;
    const vb_ss = sm * bn + vt1_ss * bt1_ss + vt2_ss * bt2_ss;

    if (sm >= 0.0) {
        const e_lss = e_ls - sqrt_rl * (vbl_s - vb_ss) * sgn_bn;
        return .{
            .rho = fl.rho + sl * (rho_ls - wl.rho),
            .mn = fl.mn + sl * (rho_ls * sm - wl.rho * wl.vn),
            .mt1 = fl.mt1 + sl * (rho_ls * vt1_ls - wl.rho * wl.vt1) + sl_s * (rho_ls * (vt1_ss - vt1_ls)),
            .mt2 = fl.mt2 + sl * (rho_ls * vt2_ls - wl.rho * wl.vt2) + sl_s * (rho_ls * (vt2_ss - vt2_ls)),
            .e = fl.e + sl * (e_ls - el) + sl_s * (e_lss - e_ls),
            .bt1 = fl.bt1 + sl * (bt1_ls - wl.bt1) + sl_s * (bt1_ss - bt1_ls),
            .bt2 = fl.bt2 + sl * (bt2_ls - wl.bt2) + sl_s * (bt2_ss - bt2_ls),
        };
    } else {
        const e_rss = e_rs + sqrt_rr * (vbr_s - vb_ss) * sgn_bn;
        return .{
            .rho = fr.rho + sr * (rho_rs - wr.rho),
            .mn = fr.mn + sr * (rho_rs * sm - wr.rho * wr.vn),
            .mt1 = fr.mt1 + sr * (rho_rs * vt1_rs - wr.rho * wr.vt1) + sr_s * (rho_rs * (vt1_ss - vt1_rs)),
            .mt2 = fr.mt2 + sr * (rho_rs * vt2_rs - wr.rho * wr.vt2) + sr_s * (rho_rs * (vt2_ss - vt2_rs)),
            .e = fr.e + sr * (e_rs - er) + sr_s * (e_rss - e_rs),
            .bt1 = fr.bt1 + sr * (bt1_rs - wr.bt1) + sr_s * (bt1_ss - bt1_rs),
            .bt2 = fr.bt2 + sr * (bt2_rs - wr.bt2) + sr_s * (bt2_ss - bt2_rs),
        };
    }
}

pub fn solveX(wl: types.Prim, wr: types.Prim, bx_face: f64) types.Flux {
    const f1 = solveHLLD1D(
        .{ .rho = wl.rho, .vn = wl.vx, .vt1 = wl.vy, .vt2 = wl.vz, .p = wl.p, .bt1 = wl.by, .bt2 = wl.bz },
        .{ .rho = wr.rho, .vn = wr.vx, .vt1 = wr.vy, .vt2 = wr.vz, .p = wr.p, .bt1 = wr.by, .bt2 = wr.bz },
        bx_face,
    );
    return .{
        .rho = f1.rho,
        .mx = f1.mn,
        .my = f1.mt1,
        .mz = f1.mt2,
        .e = f1.e,
        .bx = 0.0,
        .by = f1.bt1,
        .bz = f1.bt2,
    };
}

pub fn solveY(wl: types.Prim, wr: types.Prim, by_face: f64) types.Flux {
    // Rotate (y, z, x) -> (n, t1, t2) preserving right-handedness
    const f1 = solveHLLD1D(
        .{ .rho = wl.rho, .vn = wl.vy, .vt1 = wl.vz, .vt2 = wl.vx, .p = wl.p, .bt1 = wl.bz, .bt2 = wl.bx },
        .{ .rho = wr.rho, .vn = wr.vy, .vt1 = wr.vz, .vt2 = wr.vx, .p = wr.p, .bt1 = wr.bz, .bt2 = wr.bx },
        by_face,
    );
    return .{
        .rho = f1.rho,
        .mx = f1.mt2,
        .my = f1.mn,
        .mz = f1.mt1,
        .e = f1.e,
        .bx = f1.bt2,
        .by = 0.0,
        .bz = f1.bt1,
    };
}
