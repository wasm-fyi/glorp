const types = @import("types.zig");

const NX = types.NX;
const NY = types.NY;

/// Gardiner & Stone (2005) upwind Constrained Transport corner EMF reconstruction.
/// Corner (i, j) is located at physical grid vertex (x_{i-1/2}, y_{j-1/2}) for i in 0..NX, j in 0..NY.
/// Induction sign convention:
///   Ez = vy*Bx - vx*By
///   On X-face: Fx_By = vx*By - vy*Bx = -Ez_x  =>  Ez_x = -Fx_By
///   On Y-face: Fy_Bx = vy*Bx - vx*By = +Ez_y  =>  Ez_y = +Fy_Bx
pub fn reconstructCornerEmf(ws: *types.Workspace) void {
    var j: usize = 0;
    while (j < NY) : (j += 1) {
        const jm = types.wrapY(@as(isize, @intCast(j)) - 1);
        const jp = j;

        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const im = types.wrapX(@as(isize, @intCast(i)) - 1);
            const ip = i;

            // Face EMFs surrounding corner (i, j):
            // X-faces at x = i-1/2 in rows jm (south) and jp (north)
            const ex_s = -ws.fx_by[types.faceXIdx(i, jm)];
            const ex_n = -ws.fx_by[types.faceXIdx(i, jp)];
            // Y-faces at y = j-1/2 in cols im (west) and ip (east)
            const ey_w = ws.fy_bx[types.faceYIdx(im, j)];
            const ey_e = ws.fy_bx[types.faceYIdx(ip, j)];

            // Reference cell-centered EMFs in the 4 quadrants around the corner
            const ec_sw = ws.ez_cell[types.cellIdx(im, jm)];
            const ec_se = ws.ez_cell[types.cellIdx(ip, jm)];
            const ec_nw = ws.ez_cell[types.cellIdx(im, jp)];
            const ec_ne = ws.ez_cell[types.cellIdx(ip, jp)];

            // Upwind contact-mode EMF derivative slopes (Gardiner & Stone 2005, Eq. 41)
            const mx_s = ws.fx_rho[types.faceXIdx(i, jm)];
            const mx_n = ws.fx_rho[types.faceXIdx(i, jp)];
            const my_w = ws.fy_rho[types.faceYIdx(im, j)];
            const my_e = ws.fy_rho[types.faceYIdx(ip, j)];

            // dEz/dy along south X-face (i, jm): upwind from west or east cell
            const dey_sw = ey_w - ec_sw;
            const dey_se = ey_e - ec_se;
            const d_s = if (mx_s > 0.0) dey_sw else if (mx_s < 0.0) dey_se else 0.5 * (dey_sw + dey_se);

            // dEz/dy along north X-face (i, jp)
            const dey_nw = ec_nw - ey_w;
            const dey_ne = ec_ne - ey_e;
            const d_n = if (mx_n > 0.0) dey_nw else if (mx_n < 0.0) dey_ne else 0.5 * (dey_nw + dey_ne);

            // dEz/dx along west Y-face (im, j)
            const dex_ws = ex_s - ec_sw;
            const dex_wn = ex_n - ec_nw;
            const d_w = if (my_w > 0.0) dex_ws else if (my_w < 0.0) dex_wn else 0.5 * (dex_ws + dex_wn);

            // dEz/dx along east Y-face (ip, j)
            const dex_es = ec_se - ex_s;
            const dex_en = ec_ne - ex_n;
            const d_e = if (my_e > 0.0) dex_es else if (my_e < 0.0) dex_en else 0.5 * (dex_es + dex_en);

            ws.ez_corner[types.cornerIdx(i, j)] = 0.25 * (ex_s + ex_n + ey_w + ey_e) +
                0.25 * (d_s - d_n + d_w - d_e);
        }

        // Periodic right corner column i = NX
        ws.ez_corner[types.cornerIdx(NX, j)] = ws.ez_corner[types.cornerIdx(0, j)];
    }

    // Periodic top corner row j = NY
    var ix: usize = 0;
    while (ix <= NX) : (ix += 1) {
        ws.ez_corner[types.cornerIdx(ix, NY)] = ws.ez_corner[types.cornerIdx(ix, 0)];
    }
}

/// Applies one Euler stage update from `src` + dt * L(eval) -> `dst` (with convex SSP blend alpha).
/// When alpha == 0.0: dst = src + dt * L(eval)  (RK2 stage 1)
/// When alpha == 0.5: dst = 0.5 * src + 0.5 * (eval + dt * L(eval))  (RK2 stage 2)
pub fn advanceStage(
    ws: *const types.Workspace,
    src: *const types.StateGrid,
    eval: *const types.StateGrid,
    dst: *types.StateGrid,
    dt: f64,
    dx: f64,
    dy: f64,
    alpha: f64,
) void {
    const beta = 1.0 - alpha;
    const dtdx = dt / dx;
    const dtdy = dt / dy;

    // 1. Update cell-centered hydrodynamic conserved variables & Bz
    var j: usize = 0;
    while (j < NY) : (j += 1) {
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const c = types.cellIdx(i, j);
            const fx_l = types.faceXIdx(i, j);
            const fx_r = types.faceXIdx(i + 1, j);
            const fy_b = types.faceYIdx(i, j);
            const fy_t = types.faceYIdx(i, j + 1);

            const rho_n = eval.rho[c] - dtdx * (ws.fx_rho[fx_r] - ws.fx_rho[fx_l]) - dtdy * (ws.fy_rho[fy_t] - ws.fy_rho[fy_b]);
            const mx_n = eval.mx[c] - dtdx * (ws.fx_mx[fx_r] - ws.fx_mx[fx_l]) - dtdy * (ws.fy_mx[fy_t] - ws.fy_mx[fy_b]);
            const my_n = eval.my[c] - dtdx * (ws.fx_my[fx_r] - ws.fx_my[fx_l]) - dtdy * (ws.fy_my[fy_t] - ws.fy_my[fy_b]);
            const mz_n = eval.mz[c] - dtdx * (ws.fx_mz[fx_r] - ws.fx_mz[fx_l]) - dtdy * (ws.fy_mz[fy_t] - ws.fy_mz[fy_b]);
            const e_n = eval.e[c] - dtdx * (ws.fx_e[fx_r] - ws.fx_e[fx_l]) - dtdy * (ws.fy_e[fy_t] - ws.fy_e[fy_b]);
            const bz_n = eval.bz_c[c] - dtdx * (ws.fx_bz[fx_r] - ws.fx_bz[fx_l]) - dtdy * (ws.fy_bz[fy_t] - ws.fy_bz[fy_b]);

            dst.rho[c] = @max(alpha * src.rho[c] + beta * rho_n, types.RHO_FLOOR);
            dst.mx[c] = alpha * src.mx[c] + beta * mx_n;
            dst.my[c] = alpha * src.my[c] + beta * my_n;
            dst.mz[c] = alpha * src.mz[c] + beta * mz_n;
            dst.e[c] = alpha * src.e[c] + beta * e_n;
            dst.bz_c[c] = alpha * src.bz_c[c] + beta * bz_n;
            dst.bx_c[c] = eval.bx_c[c];
            dst.by_c[c] = eval.by_c[c];
        }
    }

    // 2. Exact Constrained-Transport Faraday update on staggered face magnetic fields
    // dBx/dt = -dEz/dy
    var jx: usize = 0;
    while (jx < NY) : (jx += 1) {
        var ix: usize = 0;
        while (ix <= NX) : (ix += 1) {
            const fidx = types.faceXIdx(ix, jx);
            const ez_top = ws.ez_corner[types.cornerIdx(ix, jx + 1)];
            const ez_bot = ws.ez_corner[types.cornerIdx(ix, jx)];
            const bx_n = eval.bx_f[fidx] - dtdy * (ez_top - ez_bot);
            dst.bx_f[fidx] = alpha * src.bx_f[fidx] + beta * bx_n;
        }
    }

    // dBy/dt = +dEz/dx
    var jy: usize = 0;
    while (jy <= NY) : (jy += 1) {
        var iy: usize = 0;
        while (iy < NX) : (iy += 1) {
            const fidx = types.faceYIdx(iy, jy);
            const ez_right = ws.ez_corner[types.cornerIdx(iy + 1, jy)];
            const ez_left = ws.ez_corner[types.cornerIdx(iy, jy)];
            const by_n = eval.by_f[fidx] + dtdx * (ez_right - ez_left);
            dst.by_f[fidx] = alpha * src.by_f[fidx] + beta * by_n;
        }
    }

    // 3. Re-sync cell-centered Bx, By from divergence-free staggered face fields
    dst.syncFaceBToCenters();
}

/// Computes exact max |div(B)| across every cell in the domain.
pub fn maxDivB(g: *const types.StateGrid, dx: f64, dy: f64) f64 {
    const inv_dx = 1.0 / dx;
    const inv_dy = 1.0 / dy;
    var max_div: f64 = 0.0;
    var j: usize = 0;
    while (j < NY) : (j += 1) {
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const dbx = (g.bx_f[types.faceXIdx(i + 1, j)] - g.bx_f[types.faceXIdx(i, j)]) * inv_dx;
            const dby = (g.by_f[types.faceYIdx(i, j + 1)] - g.by_f[types.faceYIdx(i, j)]) * inv_dy;
            const div = @abs(dbx + dby);
            if (div > max_div) max_div = div;
        }
    }
    return max_div;
}
