const types = @import("types.zig");
const hlld = @import("hlld.zig");

const NX = types.NX;
const NY = types.NY;

/// Monotonized Central (MC) slope limiter for TVD 2nd-order PLM reconstruction.
inline fn mcSlope(qm: f64, q0: f64, qp: f64) f64 {
    const dl = q0 - qm;
    const dr = qp - q0;
    if (dl * dr <= 0.0) return 0.0;
    const dc = 0.5 * (qp - qm);
    const lim = @min(2.0 * @abs(dl), @min(2.0 * @abs(dr), @abs(dc)));
    return if (dc >= 0.0) lim else -lim;
}

inline fn reconstructPair(wm: types.Prim, w0: types.Prim, wp: types.Prim, wp2: types.Prim) struct { l: types.Prim, r: types.Prim } {
    const sl_rho = mcSlope(wm.rho, w0.rho, wp.rho);
    const sr_rho = mcSlope(w0.rho, wp.rho, wp2.rho);
    const sl_vx = mcSlope(wm.vx, w0.vx, wp.vx);
    const sr_vx = mcSlope(w0.vx, wp.vx, wp2.vx);
    const sl_vy = mcSlope(wm.vy, w0.vy, wp.vy);
    const sr_vy = mcSlope(w0.vy, wp.vy, wp2.vy);
    const sl_vz = mcSlope(wm.vz, w0.vz, wp.vz);
    const sr_vz = mcSlope(w0.vz, wp.vz, wp2.vz);
    const sl_p = mcSlope(wm.p, w0.p, wp.p);
    const sr_p = mcSlope(w0.p, wp.p, wp2.p);
    const sl_bx = mcSlope(wm.bx, w0.bx, wp.bx);
    const sr_bx = mcSlope(w0.bx, wp.bx, wp2.bx);
    const sl_by = mcSlope(wm.by, w0.by, wp.by);
    const sr_by = mcSlope(w0.by, wp.by, wp2.by);
    const sl_bz = mcSlope(wm.bz, w0.bz, wp.bz);
    const sr_bz = mcSlope(w0.bz, wp.bz, wp2.bz);

    return .{
        .l = .{
            .rho = @max(w0.rho + 0.5 * sl_rho, types.RHO_FLOOR),
            .vx = w0.vx + 0.5 * sl_vx,
            .vy = w0.vy + 0.5 * sl_vy,
            .vz = w0.vz + 0.5 * sl_vz,
            .p = @max(w0.p + 0.5 * sl_p, types.P_FLOOR),
            .bx = w0.bx + 0.5 * sl_bx,
            .by = w0.by + 0.5 * sl_by,
            .bz = w0.bz + 0.5 * sl_bz,
        },
        .r = .{
            .rho = @max(wp.rho - 0.5 * sr_rho, types.RHO_FLOOR),
            .vx = wp.vx - 0.5 * sr_vx,
            .vy = wp.vy - 0.5 * sr_vy,
            .vz = wp.vz - 0.5 * sr_vz,
            .p = @max(wp.p - 0.5 * sr_p, types.P_FLOOR),
            .bx = wp.bx - 0.5 * sr_bx,
            .by = wp.by - 0.5 * sr_by,
            .bz = wp.bz - 0.5 * sr_bz,
        },
    };
}

/// Computes all X-face and Y-face HLLD Riemann fluxes using 2nd-order PLM reconstruction.
pub fn computeFluxes(ws: *types.Workspace, g: *const types.StateGrid) void {
    // X-direction face fluxes: interface i separates cell (i-1) and cell (i), periodic in X
    var j: usize = 0;
    while (j < NY) : (j += 1) {
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const ii: isize = @intCast(i);
            const im2 = types.wrapX(ii - 2);
            const im1 = types.wrapX(ii - 1);
            const ip0 = i;
            const ip1 = types.wrapX(ii + 1);

            const pair = reconstructPair(
                ws.loadPrim(types.cellIdx(im2, j)),
                ws.loadPrim(types.cellIdx(im1, j)),
                ws.loadPrim(types.cellIdx(ip0, j)),
                ws.loadPrim(types.cellIdx(ip1, j)),
            );

            const fidx = types.faceXIdx(i, j);
            const bx_face = g.bx_f[fidx];
            const flx = hlld.solveX(pair.l, pair.r, bx_face);

            ws.fx_rho[fidx] = flx.rho;
            ws.fx_mx[fidx] = flx.mx;
            ws.fx_my[fidx] = flx.my;
            ws.fx_mz[fidx] = flx.mz;
            ws.fx_e[fidx] = flx.e;
            ws.fx_by[fidx] = flx.by;
            ws.fx_bz[fidx] = flx.bz;
        }
        // Periodic duplicate at right boundary i = NX
        const f0 = types.faceXIdx(0, j);
        const fnx = types.faceXIdx(NX, j);
        ws.fx_rho[fnx] = ws.fx_rho[f0];
        ws.fx_mx[fnx] = ws.fx_mx[f0];
        ws.fx_my[fnx] = ws.fx_my[f0];
        ws.fx_mz[fnx] = ws.fx_mz[f0];
        ws.fx_e[fnx] = ws.fx_e[f0];
        ws.fx_by[fnx] = ws.fx_by[f0];
        ws.fx_bz[fnx] = ws.fx_bz[f0];
    }

    // Y-direction face fluxes: interface j separates cell (j-1) and cell (j), periodic in Y
    var j2: usize = 0;
    while (j2 < NY) : (j2 += 1) {
        const jj: isize = @intCast(j2);
        const jm2 = types.wrapY(jj - 2);
        const jm1 = types.wrapY(jj - 1);
        const jp0 = j2;
        const jp1 = types.wrapY(jj + 1);

        var ix: usize = 0;
        while (ix < NX) : (ix += 1) {
            const pair = reconstructPair(
                ws.loadPrim(types.cellIdx(ix, jm2)),
                ws.loadPrim(types.cellIdx(ix, jm1)),
                ws.loadPrim(types.cellIdx(ix, jp0)),
                ws.loadPrim(types.cellIdx(ix, jp1)),
            );

            const fidx = types.faceYIdx(ix, j2);
            const by_face = g.by_f[fidx];
            const flx = hlld.solveY(pair.l, pair.r, by_face);

            ws.fy_rho[fidx] = flx.rho;
            ws.fy_mx[fidx] = flx.mx;
            ws.fy_my[fidx] = flx.my;
            ws.fy_mz[fidx] = flx.mz;
            ws.fy_e[fidx] = flx.e;
            ws.fy_bx[fidx] = flx.bx;
            ws.fy_bz[fidx] = flx.bz;
        }
    }

    // Periodic duplicate at top boundary j = NY
    var ix_top: usize = 0;
    while (ix_top < NX) : (ix_top += 1) {
        const f0 = types.faceYIdx(ix_top, 0);
        const fny = types.faceYIdx(ix_top, NY);
        ws.fy_rho[fny] = ws.fy_rho[f0];
        ws.fy_mx[fny] = ws.fy_mx[f0];
        ws.fy_my[fny] = ws.fy_my[f0];
        ws.fy_mz[fny] = ws.fy_mz[f0];
        ws.fy_e[fny] = ws.fy_e[f0];
        ws.fy_bx[fny] = ws.fy_bx[f0];
        ws.fy_bz[fny] = ws.fy_bz[f0];
    }
}
