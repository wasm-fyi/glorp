const types = @import("types.zig");
const deriv = @import("derivatives.zig");

extern fn flow_mem_archive_uv(slot: u64, u_ptr: [*]const f32, v_ptr: [*]const f32, n_floats: u64) void;
extern fn flow_mem_energy_relaxed(slot: u64, n_floats: u64) f32;

fn clampFloat(v: f32, lo: f32, hi: f32) f32 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn upsampleFlow2x(
    u_in: []const f32,
    v_in: []const f32,
    sw: usize,
    sh: usize,
    u_out: []f32,
    v_out: []f32,
    dw: usize,
    dh: usize,
) void {
    for (0..dh) |y| {
        const sy = (@as(f32, @floatFromInt(y)) + 0.5) * 0.5 - 0.5;
        const y0: usize = if (sy <= 0.0) 0 else @min(@as(usize, @intFromFloat(sy)), sh - 1);
        const y1: usize = @min(y0 + 1, sh - 1);
        const fy = clampFloat(sy - @as(f32, @floatFromInt(y0)), 0.0, 1.0);

        for (0..dw) |x| {
            const sx = (@as(f32, @floatFromInt(x)) + 0.5) * 0.5 - 0.5;
            const x0: usize = if (sx <= 0.0) 0 else @min(@as(usize, @intFromFloat(sx)), sw - 1);
            const x1: usize = @min(x0 + 1, sw - 1);
            const fx = clampFloat(sx - @as(f32, @floatFromInt(x0)), 0.0, 1.0);

            const w00 = (1.0 - fx) * (1.0 - fy);
            const w10 = fx * (1.0 - fy);
            const w01 = (1.0 - fx) * fy;
            const w11 = fx * fy;

            const idx00 = y0 * sw + x0;
            const idx10 = y0 * sw + x1;
            const idx01 = y1 * sw + x0;
            const idx11 = y1 * sw + x1;

            const dst_idx = y * dw + x;
            u_out[dst_idx] = 2.0 * (u_in[idx00] * w00 + u_in[idx10] * w10 + u_in[idx01] * w01 + u_in[idx11] * w11);
            v_out[dst_idx] = 2.0 * (v_in[idx00] * w00 + v_in[idx10] * w10 + v_in[idx01] * w01 + v_in[idx11] * w11);
        }
    }
}

/// Horn-Schunck 8-neighbor weighted Laplacian average:
/// 1/6 on cardinal neighbors + 1/12 on diagonal neighbors.
inline fn laplacianAvg(f: []const f32, x: usize, y: usize, w: usize, h: usize) f32 {
    const xm = if (x > 0) x - 1 else 0;
    const xp = if (x + 1 < w) x + 1 else w - 1;
    const ym = if (y > 0) y - 1 else 0;
    const yp = if (y + 1 < h) y + 1 else h - 1;

    const cardinal = f[ym * w + x] + f[yp * w + x] + f[y * w + xm] + f[y * w + xp];
    const diag = f[ym * w + xm] + f[ym * w + xp] + f[yp * w + xm] + f[yp * w + xp];
    return cardinal * (1.0 / 6.0) + diag * (1.0 / 12.0);
}

/// Ping-pong + Red-Black Gauss-Seidel SOR solver for the Horn-Schunck Euler-Lagrange PDE.
fn solveRedBlackSor(
    ix: []const f32,
    iy: []const f32,
    it: []const f32,
    du_ping: []f32,
    dv_ping: []f32,
    du_pong: []f32,
    dv_pong: []f32,
    w: usize,
    h: usize,
    params: types.HsParams,
) void {
    const n = w * h;
    @memset(du_ping[0..n], 0.0);
    @memset(dv_ping[0..n], 0.0);
    @memset(du_pong[0..n], 0.0);
    @memset(dv_pong[0..n], 0.0);

    const one_minus_omega = 1.0 - params.omega;

    for (0..params.sor_iters) |_| {
        // Phase 1 (Red): read ping -> write pong for (x + y) even, copy odd
        for (0..h) |y| {
            for (0..w) |x| {
                const idx = y * w + x;
                if (((x + y) & 1) == 0) {
                    const u_avg = laplacianAvg(du_ping, x, y, w, h);
                    const v_avg = laplacianAvg(dv_ping, x, y, w, h);
                    const gx = ix[idx];
                    const gy = iy[idx];
                    const gt = it[idx];
                    const denom = params.alpha_sq + gx * gx + gy * gy;
                    const p = (gx * u_avg + gy * v_avg + gt) / denom;
                    const u_gs = u_avg - gx * p;
                    const v_gs = v_avg - gy * p;
                    du_pong[idx] = one_minus_omega * du_ping[idx] + params.omega * u_gs;
                    dv_pong[idx] = one_minus_omega * dv_ping[idx] + params.omega * v_gs;
                } else {
                    du_pong[idx] = du_ping[idx];
                    dv_pong[idx] = dv_ping[idx];
                }
            }
        }

        // Phase 2 (Black): read pong -> write ping for (x + y) odd, copy even
        for (0..h) |y| {
            for (0..w) |x| {
                const idx = y * w + x;
                if (((x + y) & 1) == 1) {
                    const u_avg = laplacianAvg(du_pong, x, y, w, h);
                    const v_avg = laplacianAvg(dv_pong, x, y, w, h);
                    const gx = ix[idx];
                    const gy = iy[idx];
                    const gt = it[idx];
                    const denom = params.alpha_sq + gx * gx + gy * gy;
                    const p = (gx * u_avg + gy * v_avg + gt) / denom;
                    const u_gs = u_avg - gx * p;
                    const v_gs = v_avg - gy * p;
                    du_ping[idx] = one_minus_omega * du_pong[idx] + params.omega * u_gs;
                    dv_ping[idx] = one_minus_omega * dv_pong[idx] + params.omega * v_gs;
                } else {
                    du_ping[idx] = du_pong[idx];
                    dv_ping[idx] = dv_pong[idx];
                }
            }
        }
    }
}

/// Runs multi-scale variational Horn-Schunck Red-Black SOR across all pyramid levels
/// and archives ping-pong flow fields into secondary memory64.
pub fn runMultiScaleHornSchunck(ws: *types.HsWorkspace, params: types.HsParams, seq_slot: u64) f32 {
    const coarse = types.LEVELS[types.NUM_LEVELS - 1];
    @memset(ws.u_ping[0 .. coarse.w * coarse.h], 0.0);
    @memset(ws.v_ping[0 .. coarse.w * coarse.h], 0.0);

    var energy_acc: f32 = 0.0;

    var lvl_idx: usize = types.NUM_LEVELS;
    while (lvl_idx > 0) {
        lvl_idx -= 1;
        const lvl = types.LEVELS[lvl_idx];
        const w = lvl.w;
        const h = lvl.h;
        const n = w * h;

        const img0 = ws.pyr0[lvl.offset .. lvl.offset + n];
        const img1 = ws.pyr1[lvl.offset .. lvl.offset + n];

        if (lvl_idx < types.NUM_LEVELS - 1) {
            const prev = types.LEVELS[lvl_idx + 1];
            const pn = prev.w * prev.h;
            @memcpy(ws.u_pong[0..pn], ws.u_ping[0..pn]);
            @memcpy(ws.v_pong[0..pn], ws.v_ping[0..pn]);
            upsampleFlow2x(ws.u_pong, ws.v_pong, prev.w, prev.h, ws.u_ping, ws.v_ping, w, h);
        }

        for (0..params.warp_iters) |_| {
            deriv.warpFrameBilinear(img1, ws.u_ping, ws.v_ping, ws.warped1, w, h);
            deriv.computeHornSchunckDerivatives(img0, ws.warped1, ws.ix, ws.iy, ws.it, w, h);

            solveRedBlackSor(
                ws.ix,
                ws.iy,
                ws.it,
                ws.du,
                ws.dv,
                ws.u_pong,
                ws.v_pong,
                w,
                h,
                params,
            );

            for (0..n) |i| {
                ws.u_ping[i] = clampFloat(ws.u_ping[i] + ws.du[i], -14.0, 14.0);
                ws.v_ping[i] = clampFloat(ws.v_ping[i] + ws.dv[i], -14.0, 14.0);
            }
        }

        const archive_slot = seq_slot * 4 + @as(u64, @intCast(lvl_idx));
        flow_mem_archive_uv(archive_slot, ws.u_ping.ptr, ws.v_ping.ptr, @intCast(n));
        energy_acc += flow_mem_energy_relaxed(archive_slot, @intCast(n));
    }

    return energy_acc;
}
