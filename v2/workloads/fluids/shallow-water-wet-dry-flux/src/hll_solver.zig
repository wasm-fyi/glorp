const bath = @import("bathymetry.zig");

pub const NX = bath.NX;
pub const NY = bath.NY;
pub const NCELLS = bath.NCELLS;
pub const DX = bath.DX;
pub const GRAV = bath.GRAV;
pub const H_DRY: f32 = 1e-4;

pub const Vec4 = @Vector(4, f32);

inline fn load4(arr: *const [NCELLS]f32, i: usize) Vec4 {
    return arr[i..][0..4].*;
}

inline fn store4(arr: *[NCELLS]f32, i: usize, v: Vec4) void {
    arr[i..][0..4].* = v;
}

pub const ShallowWater = struct {
    z: [NCELLS]f32,
    h: [NCELLS]f32,
    hu: [NCELLS]f32,
    hv: [NCELLS]f32,
    h_new: [NCELLS]f32,
    hu_new: [NCELLS]f32,
    hv_new: [NCELLS]f32,

    // Interface fluxes & hydrostatic bed-slope sources
    fx_h: [NCELLS]f32,
    fx_hu: [NCELLS]f32,
    fx_hv: [NCELLS]f32,
    sx_l: [NCELLS]f32,
    sx_r: [NCELLS]f32,

    fy_h: [NCELLS]f32,
    fy_hu: [NCELLS]f32,
    fy_hv: [NCELLS]f32,
    sy_b: [NCELLS]f32,
    sy_t: [NCELLS]f32,
};

const FluxResult = struct {
    fh: f32,
    fhu: f32,
    fhv: f32,
    s_left: f32,
    s_right: f32,
};

/// Audusse-Bouchut-Bristeau well-balanced hydrostatic reconstruction + HLL Riemann flux
inline fn hllHydrostaticFlux(
    h_l: f32,
    hu_l: f32,
    hv_l: f32,
    z_l: f32,
    h_r: f32,
    hu_r: f32,
    hv_r: f32,
    z_r: f32,
) FluxResult {
    const z_star = @max(z_l, z_r);
    const hl_star = @max(0.0, h_l + z_l - z_star);
    const hr_star = @max(0.0, h_r + z_r - z_star);

    // Well-balanced hydrostatic pressure source terms on left & right of interface
    const half_g: f32 = 0.5 * GRAV;
    const s_left = half_g * (h_l * h_l - hl_star * hl_star);
    const s_right = half_g * (h_r * h_r - hr_star * hr_star);

    if (hl_star <= H_DRY and hr_star <= H_DRY) {
        return .{ .fh = 0.0, .fhu = 0.0, .fhv = 0.0, .s_left = s_left, .s_right = s_right };
    }

    var ul: f32 = 0.0;
    var vl: f32 = 0.0;
    if (h_l > H_DRY) {
        const inv = 1.0 / h_l;
        ul = hu_l * inv;
        vl = hv_l * inv;
    }
    var ur: f32 = 0.0;
    var vr: f32 = 0.0;
    if (h_r > H_DRY) {
        const inv = 1.0 / h_r;
        ur = hu_r * inv;
        vr = hv_r * inv;
    }

    const cl = @sqrt(GRAV * hl_star);
    const cr = @sqrt(GRAV * hr_star);

    // Einfeldt / Davis wave speed bounds with dry-bed protection
    var sl: f32 = undefined;
    var sr: f32 = undefined;
    if (hl_star <= H_DRY) {
        sl = ur - 2.0 * cr;
        sr = ur + cr;
    } else if (hr_star <= H_DRY) {
        sl = ul - cl;
        sr = ul + 2.0 * cl;
    } else {
        sl = @min(ul - cl, ur - cr);
        sr = @max(ul + cl, ur + cr);
    }

    const q_hl = hl_star * ul;
    const q_hr = hr_star * ur;
    const f_hl = q_hl;
    const f_hr = q_hr;
    const f_hul = q_hl * ul + half_g * hl_star * hl_star;
    const f_hur = q_hr * ur + half_g * hr_star * hr_star;
    const f_hvl = q_hl * vl;
    const f_hvr = q_hr * vr;

    if (sl >= 0.0) {
        return .{ .fh = f_hl, .fhu = f_hul, .fhv = f_hvl, .s_left = s_left, .s_right = s_right };
    } else if (sr <= 0.0) {
        return .{ .fh = f_hr, .fhu = f_hur, .fhv = f_hvr, .s_left = s_left, .s_right = s_right };
    } else {
        const inv_ds = 1.0 / (sr - sl);
        const fh = (sr * f_hl - sl * f_hr + sl * sr * (hr_star - hl_star)) * inv_ds;
        const fhu = (sr * f_hul - sl * f_hur + sl * sr * (q_hr - q_hl)) * inv_ds;
        const fhv = (sr * f_hvl - sl * f_hvr + sl * sr * (hr_star * vr - hl_star * vl)) * inv_ds;
        return .{ .fh = fh, .fhu = fhu, .fhv = fhv, .s_left = s_left, .s_right = s_right };
    }
}

pub fn stepShallowWater(sw: *ShallowWater, dt: f32, manning_n: f32) void {
    // 1. X-direction hydrostatic HLL Riemann fluxes
    for (0..NY) |y| {
        const row = y * NX;
        for (0..NX - 1) |x| {
            const il = row + x;
            const ir = il + 1;
            const r = hllHydrostaticFlux(
                sw.h[il],
                sw.hu[il],
                sw.hv[il],
                sw.z[il],
                sw.h[ir],
                sw.hu[ir],
                sw.hv[ir],
                sw.z[ir],
            );
            sw.fx_h[il] = r.fh;
            sw.fx_hu[il] = r.fhu;
            sw.fx_hv[il] = r.fhv;
            sw.sx_l[il] = r.s_left;
            sw.sx_r[il] = r.s_right;
        }
    }

    // 2. Y-direction hydrostatic HLL Riemann fluxes (swap u <-> v for normal/tangential)
    for (0..NY - 1) |y| {
        const row = y * NX;
        const row_n = (y + 1) * NX;
        for (0..NX) |x| {
            const ib = row + x;
            const it = row_n + x;
            const r = hllHydrostaticFlux(
                sw.h[ib],
                sw.hv[ib],
                sw.hu[ib],
                sw.z[ib],
                sw.h[it],
                sw.hv[it],
                sw.hu[it],
                sw.z[it],
            );
            sw.fy_h[ib] = r.fh;
            sw.fy_hv[ib] = r.fhu;
            sw.fy_hu[ib] = r.fhv;
            sw.sy_b[ib] = r.s_left;
            sw.sy_t[ib] = r.s_right;
        }
    }

    // 3. SIMD128 conservative update + well-balanced bed-slope source + Manning friction
    const v_dt_dx: Vec4 = @splat(dt / DX);
    const v_zero: Vec4 = @splat(0.0);
    const v_hdry: Vec4 = @splat(H_DRY);
    const v_one: Vec4 = @splat(1.0);
    const v_fric_c: Vec4 = @splat(dt * GRAV * manning_n * manning_n);

    for (1..NY - 1) |y| {
        const row = y * NX;
        const row_m = (y - 1) * NX;
        var x: usize = 1;
        while (x + 4 <= NX - 1) : (x += 4) {
            const idx = row + x;
            const h_c = load4(&sw.h, idx);
            const hu_c = load4(&sw.hu, idx);
            const hv_c = load4(&sw.hv, idx);

            const d_fx_h = load4(&sw.fx_h, idx) - load4(&sw.fx_h, idx - 1);
            const d_fy_h = load4(&sw.fy_h, idx) - load4(&sw.fy_h, row_m + x);
            const h_n = @max(h_c - v_dt_dx * (d_fx_h + d_fy_h), v_zero);

            const d_fx_hu = (load4(&sw.fx_hu, idx) + load4(&sw.sx_l, idx)) -
                (load4(&sw.fx_hu, idx - 1) + load4(&sw.sx_r, idx - 1));
            const d_fy_hu = load4(&sw.fy_hu, idx) - load4(&sw.fy_hu, row_m + x);

            const d_fx_hv = load4(&sw.fx_hv, idx) - load4(&sw.fx_hv, idx - 1);
            const d_fy_hv = (load4(&sw.fy_hv, idx) + load4(&sw.sy_b, idx)) -
                (load4(&sw.fy_hv, row_m + x) + load4(&sw.sy_t, row_m + x));

            const hu_star = hu_c - v_dt_dx * (d_fx_hu + d_fy_hu);
            const hv_star = hv_c - v_dt_dx * (d_fx_hv + d_fy_hv);

            // Semi-implicit Manning bed friction: (hu) / (1 + dt * g * n^2 * |u| / h^(4/3))
            const wet = h_n > v_hdry;
            const safe_h = @select(f32, wet, h_n, v_one);
            const u = @select(f32, wet, hu_star / safe_h, v_zero);
            const v = @select(f32, wet, hv_star / safe_h, v_zero);
            const spd = @sqrt(u * u + v * v);
            const h43 = safe_h * @sqrt(@sqrt(safe_h));
            const denom = v_one + v_fric_c * spd / @max(h43, @as(Vec4, @splat(1e-3)));
            const hu_n = @select(f32, wet, hu_star / denom, v_zero);
            const hv_n = @select(f32, wet, hv_star / denom, v_zero);

            store4(&sw.h_new, idx, h_n);
            store4(&sw.hu_new, idx, hu_n);
            store4(&sw.hv_new, idx, hv_n);
        }
        while (x < NX - 1) : (x += 1) {
            const idx = row + x;
            const h_n = @max(sw.h[idx] - (dt / DX) * ((sw.fx_h[idx] - sw.fx_h[idx - 1]) + (sw.fy_h[idx] - sw.fy_h[row_m + x])), 0.0);
            const hu_star = sw.hu[idx] - (dt / DX) * (((sw.fx_hu[idx] + sw.sx_l[idx]) - (sw.fx_hu[idx - 1] + sw.sx_r[idx - 1])) + (sw.fy_hu[idx] - sw.fy_hu[row_m + x]));
            const hv_star = sw.hv[idx] - (dt / DX) * ((sw.fx_hv[idx] - sw.fx_hv[idx - 1]) + ((sw.fy_hv[idx] + sw.sy_b[idx]) - (sw.fy_hv[row_m + x] + sw.sy_t[row_m + x])));
            sw.h_new[idx] = h_n;
            if (h_n > H_DRY) {
                const u = hu_star / h_n;
                const v = hv_star / h_n;
                const spd = @sqrt(u * u + v * v);
                const h43 = h_n * @sqrt(@sqrt(h_n));
                const denom = 1.0 + dt * GRAV * manning_n * manning_n * spd / @max(h43, 1e-3);
                sw.hu_new[idx] = hu_star / denom;
                sw.hv_new[idx] = hv_star / denom;
            } else {
                sw.hu_new[idx] = 0.0;
                sw.hv_new[idx] = 0.0;
            }
        }
    }

    // Hydrostatic reflective boundaries (zero-gradient surface elevation eta = h + z)
    for (0..NX) |x| {
        sw.h_new[x] = @max(0.0, sw.h_new[NX + x] + sw.z[NX + x] - sw.z[x]);
        sw.hu_new[x] = sw.hu_new[NX + x];
        sw.hv_new[x] = 0.0;
        const top = (NY - 1) * NX + x;
        const top_in = (NY - 2) * NX + x;
        sw.h_new[top] = @max(0.0, sw.h_new[top_in] + sw.z[top_in] - sw.z[top]);
        sw.hu_new[top] = sw.hu_new[top_in];
        sw.hv_new[top] = 0.0;
    }
    for (0..NY) |y| {
        const l = y * NX;
        const r = l + NX - 1;
        sw.h_new[l] = @max(0.0, sw.h_new[l + 1] + sw.z[l + 1] - sw.z[l]);
        sw.hu_new[l] = 0.0;
        sw.hv_new[l] = sw.hv_new[l + 1];
        sw.h_new[r] = @max(0.0, sw.h_new[r - 1] + sw.z[r - 1] - sw.z[r]);
        sw.hu_new[r] = 0.0;
        sw.hv_new[r] = sw.hv_new[r - 1];
    }

    // Bulk-memory copy back
    @memcpy(&sw.h, &sw.h_new);
    @memcpy(&sw.hu, &sw.hu_new);
    @memcpy(&sw.hv, &sw.hv_new);
}
