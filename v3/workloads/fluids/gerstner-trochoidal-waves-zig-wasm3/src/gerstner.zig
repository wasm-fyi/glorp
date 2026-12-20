const std = @import("std");
const spec = @import("spectrum.zig");

pub const SurfaceSample = struct {
    px: f64,
    py: f64,
    pz: f64,
    nx: f64,
    ny: f64,
    nz: f64,
    vx: f64,
    vy: f64,
    vz: f64,
    jacobian: f64,
    foam: f64,
};

pub fn evalGerstnerSurface(train: *const spec.WaveTrain, x0: f64, y0: f64, t: f64) SurfaceSample {
    var px: f64 = x0;
    var py: f64 = y0;
    var pz: f64 = 0.0;

    // Horizontal Jacobian matrix d(px,py)/d(x0,y0) and vertical slope d(pz)/d(x0,y0)
    var jxx: f64 = 1.0;
    var jxy: f64 = 0.0;
    var jyy: f64 = 1.0;
    var dz_dx: f64 = 0.0;
    var dz_dy: f64 = 0.0;

    var vx: f64 = 0.0;
    var vy: f64 = 0.0;
    var vz: f64 = 0.0;

    for (train.waves) |w| {
        const theta = w.k * (w.dir_x * x0 + w.dir_y * y0) - w.omega * t + w.phase;
        const c = std.math.cos(theta);
        const s = std.math.sin(theta);

        const qa = w.steepness_q * w.amplitude;
        const kqa = w.k * qa;
        const ka = w.k * w.amplitude;

        px -= qa * w.dir_x * s;
        py -= qa * w.dir_y * s;
        pz += w.amplitude * c;

        jxx -= kqa * w.dir_x * w.dir_x * c;
        jxy -= kqa * w.dir_x * w.dir_y * c;
        jyy -= kqa * w.dir_y * w.dir_y * c;

        dz_dx -= ka * w.dir_x * s;
        dz_dy -= ka * w.dir_y * s;

        vx += qa * w.omega * w.dir_x * c;
        vy += qa * w.omega * w.dir_y * c;
        vz += w.amplitude * w.omega * s;
    }

    // Tangent vector Tx = (jxx, jxy, dz_dx), Bitangent Ty = (jxy, jyy, dz_dy)
    // Normal N = Tx x Ty
    const raw_nx = jxy * dz_dy - dz_dx * jyy;
    const raw_ny = dz_dx * jxy - jxx * dz_dy;
    const raw_nz = jxx * jyy - jxy * jxy;
    const n_len = std.math.sqrt(raw_nx * raw_nx + raw_ny * raw_ny + raw_nz * raw_nz);
    const inv_len = if (n_len > 1e-12) 1.0 / n_len else 1.0;

    const jac = jxx * jyy - jxy * jxy;
    const j_crit: f64 = 0.45;
    const foam = if (jac < j_crit) (j_crit - jac) / j_crit else 0.0;

    return .{
        .px = px,
        .py = py,
        .pz = pz,
        .nx = raw_nx * inv_len,
        .ny = raw_ny * inv_len,
        .nz = raw_nz * inv_len,
        .vx = vx,
        .vy = vy,
        .vz = vz,
        .jacobian = jac,
        .foam = foam,
    };
}

pub fn verifyAnalyticalDerivatives(train: *const spec.WaveTrain, x0: f64, y0: f64, t: f64) bool {
    const eps: f64 = 1e-5;
    const c0 = evalGerstnerSurface(train, x0, y0, t);
    const pxp = evalGerstnerSurface(train, x0 + eps, y0, t);
    const pxm = evalGerstnerSurface(train, x0 - eps, y0, t);
    const pyp = evalGerstnerSurface(train, x0, y0 + eps, t);
    const pym = evalGerstnerSurface(train, x0, y0 - eps, t);

    const inv2e = 0.5 / eps;
    const tx_x = (pxp.px - pxm.px) * inv2e;
    const tx_y = (pxp.py - pxm.py) * inv2e;
    const tx_z = (pxp.pz - pxm.pz) * inv2e;

    const ty_x = (pyp.px - pym.px) * inv2e;
    const ty_y = (pyp.py - pym.py) * inv2e;
    const ty_z = (pyp.pz - pym.pz) * inv2e;

    const fd_jac = tx_x * ty_y - tx_y * ty_x;
    if (@abs(fd_jac - c0.jacobian) > 1e-5) return false;

    // Tangent vectors must be orthogonal to analytical normal
    const dot1 = tx_x * c0.nx + tx_y * c0.ny + tx_z * c0.nz;
    const dot2 = ty_x * c0.nx + ty_y * c0.ny + ty_z * c0.nz;
    if (@abs(dot1) > 1e-6 or @abs(dot2) > 1e-6) return false;

    return true;
}
