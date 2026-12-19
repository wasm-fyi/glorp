const std = @import("std");
const types = @import("types.zig");
const ct = @import("ct.zig");

const NX = types.NX;
const NY = types.NY;
const PI = std.math.pi;
const TWO_PI = 2.0 * PI;

pub const Diagnostics = struct {
    total_mass: f64,
    kinetic_energy: f64,
    magnetic_energy: f64,
    internal_energy: f64,
    cross_helicity: f64,
    current_enstrophy: f64,
    max_div_b: f64,
    field_hash: u64,
};

/// Initializes staggered Bx, By directly from corner vector potential Az(x, y):
///   Bx(i-1/2, j) = +(Az(i-1/2, j+1/2) - Az(i-1/2, j-1/2)) / dy
///   By(i, j-1/2) = -(Az(i+1/2, j-1/2) - Az(i-1/2, j-1/2)) / dx
/// Guarantees exact discrete div(B) == 0 at t = 0 to machine precision!
fn initFromVectorPotential(
    g: *types.StateGrid,
    az_corners: *const [types.NCORNER]f64,
    dx: f64,
    dy: f64,
) void {
    const inv_dx = 1.0 / dx;
    const inv_dy = 1.0 / dy;

    var jx: usize = 0;
    while (jx < NY) : (jx += 1) {
        var ix: usize = 0;
        while (ix <= NX) : (ix += 1) {
            const az_t = az_corners[types.cornerIdx(ix, jx + 1)];
            const az_b = az_corners[types.cornerIdx(ix, jx)];
            g.bx_f[types.faceXIdx(ix, jx)] = (az_t - az_b) * inv_dy;
        }
    }

    var jy: usize = 0;
    while (jy <= NY) : (jy += 1) {
        var iy: usize = 0;
        while (iy < NX) : (iy += 1) {
            const az_r = az_corners[types.cornerIdx(iy + 1, jy)];
            const az_l = az_corners[types.cornerIdx(iy, jy)];
            g.by_f[types.faceYIdx(iy, jy)] = -(az_r - az_l) * inv_dx;
        }
    }
}

/// Scenario 1: Orszag-Tang 2.5D MHD Vortex with tokamak-like toroidal guide field Bz.
pub fn initOrszagTang(ws: *types.Workspace, dx: f64, dy: f64) void {
    const g = &ws.u0;
    const b0 = 1.0 / @sqrt(4.0 * PI);
    const rho0 = 25.0 / (36.0 * PI);
    const p0 = 5.0 / (12.0 * PI);

    // Vector potential Az(x, y) = (B0 / (2*pi)) * (0.5 * cos(4*pi*x) + cos(2*pi*y))
    var jc: usize = 0;
    while (jc <= NY) : (jc += 1) {
        const y = @as(f64, @floatFromInt(jc)) * dy;
        var ic: usize = 0;
        while (ic <= NX) : (ic += 1) {
            const x = @as(f64, @floatFromInt(ic)) * dx;
            ws.ez_corner[types.cornerIdx(ic, jc)] =
                (b0 / TWO_PI) * (0.5 * @cos(2.0 * TWO_PI * x) + @cos(TWO_PI * y));
        }
    }
    initFromVectorPotential(g, &ws.ez_corner, dx, dy);

    var j: usize = 0;
    while (j < NY) : (j += 1) {
        const y = (@as(f64, @floatFromInt(j)) + 0.5) * dy;
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const x = (@as(f64, @floatFromInt(i)) + 0.5) * dx;
            const c = types.cellIdx(i, j);
            const bx = 0.5 * (g.bx_f[types.faceXIdx(i, j)] + g.bx_f[types.faceXIdx(i + 1, j)]);
            const by = 0.5 * (g.by_f[types.faceYIdx(i, j)] + g.by_f[types.faceYIdx(i, j + 1)]);
            const bz = 0.35 * b0 * (1.0 + 0.15 * @sin(TWO_PI * (x + y)));
            const vx = -@sin(TWO_PI * y);
            const vy = @sin(TWO_PI * x);
            const vz = 0.12 * @cos(TWO_PI * (x - y));
            g.storeCons(c, types.primToCons(.{
                .rho = rho0,
                .vx = vx,
                .vy = vy,
                .vz = vz,
                .p = p0,
                .bx = bx,
                .by = by,
                .bz = bz,
            }));
        }
    }
}

/// Scenario 2: Solar Coronal Loop / Double-Periodic Magnetic Reconnection Current Sheet.
pub fn initCoronalReconnection(ws: *types.Workspace, dx: f64, dy: f64) void {
    const g = &ws.u0;
    const b0: f64 = 0.85;
    const eps_tear: f64 = 0.08;
    const p_bg: f64 = 0.30;

    // Double current-sheet vector potential periodic on [0, 1]^2 + tearing mode seed
    var jc: usize = 0;
    while (jc <= NY) : (jc += 1) {
        const y = @as(f64, @floatFromInt(jc)) * dy;
        var ic: usize = 0;
        while (ic <= NX) : (ic += 1) {
            const x = @as(f64, @floatFromInt(ic)) * dx;
            const az_sheet = (b0 / TWO_PI) * @sin(TWO_PI * y);
            const az_pert = (eps_tear / TWO_PI) * @cos(TWO_PI * x) * @sin(TWO_PI * y);
            ws.ez_corner[types.cornerIdx(ic, jc)] = az_sheet + az_pert;
        }
    }
    initFromVectorPotential(g, &ws.ez_corner, dx, dy);

    var j: usize = 0;
    while (j < NY) : (j += 1) {
        const y = (@as(f64, @floatFromInt(j)) + 0.5) * dy;
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const x = (@as(f64, @floatFromInt(i)) + 0.5) * dx;
            const c = types.cellIdx(i, j);
            const bx = 0.5 * (g.bx_f[types.faceXIdx(i, j)] + g.bx_f[types.faceXIdx(i + 1, j)]);
            const by = 0.5 * (g.by_f[types.faceYIdx(i, j)] + g.by_f[types.faceYIdx(i, j + 1)]);
            const b2_xy = bx * bx + by * by;
            // Force-balanced coronal loop pressure + dense plasma arch
            const p = p_bg + 0.5 * @max(0.0, b0 * b0 - b2_xy);
            const rho = 1.0 + 0.65 * @exp(-18.0 * (y - 0.5) * (y - 0.5)) * (0.7 + 0.3 * @cos(TWO_PI * x));
            const vx = 0.25 * @sin(TWO_PI * y) * @cos(TWO_PI * x);
            const vy = 0.18 * @sin(TWO_PI * x) * @cos(TWO_PI * y);
            const vz = 0.20 * @sin(TWO_PI * (2.0 * x - y));
            const bz = 0.45 * b0 * (1.0 + 0.2 * @cos(TWO_PI * y));
            g.storeCons(c, types.primToCons(.{
                .rho = rho,
                .vx = vx,
                .vy = vy,
                .vz = vz,
                .p = p,
                .bx = bx,
                .by = by,
                .bz = bz,
            }));
        }
    }
}

pub fn computeDiagnostics(g: *const types.StateGrid, dx: f64, dy: f64) Diagnostics {
    const cell_area = dx * dy;
    const inv_2dx = 0.5 / dx;
    const inv_2dy = 0.5 / dy;

    var total_mass: f64 = 0.0;
    var ke_sum: f64 = 0.0;
    var me_sum: f64 = 0.0;
    var ie_sum: f64 = 0.0;
    var hel_sum: f64 = 0.0;
    var jz2_sum: f64 = 0.0;
    var hasher = std.hash.Wyhash.init(0x9E3779B97F4A7C15);

    var j: usize = 0;
    while (j < NY) : (j += 1) {
        const jm = types.wrapY(@as(isize, @intCast(j)) - 1);
        const jp = types.wrapY(@as(isize, @intCast(j)) + 1);
        var i: usize = 0;
        while (i < NX) : (i += 1) {
            const im = types.wrapX(@as(isize, @intCast(i)) - 1);
            const ip = types.wrapX(@as(isize, @intCast(i)) + 1);
            const c = types.cellIdx(i, j);
            const w = types.consToPrim(g.loadCons(c));

            const ke = 0.5 * w.rho * (w.vx * w.vx + w.vy * w.vy + w.vz * w.vz);
            const me = 0.5 * (w.bx * w.bx + w.by * w.by + w.bz * w.bz);
            const ie = w.p * types.INV_GAMMA_M1;

            // Out-of-plane current density Jz = dBy/dx - dBx/dy
            const dby_dx = (g.by_c[types.cellIdx(ip, j)] - g.by_c[types.cellIdx(im, j)]) * inv_2dx;
            const dbx_dy = (g.bx_c[types.cellIdx(i, jp)] - g.bx_c[types.cellIdx(i, jm)]) * inv_2dy;
            const jz = dby_dx - dbx_dy;

            total_mass += w.rho * cell_area;
            ke_sum += ke * cell_area;
            me_sum += me * cell_area;
            ie_sum += ie * cell_area;
            hel_sum += (w.vx * w.bx + w.vy * w.by + w.vz * w.bz) * cell_area;
            jz2_sum += jz * jz * cell_area;

            // Sample every 4th cell into spatial state digest
            if (((i ^ j) & 3) == 0) {
                types.hashF64(&hasher, w.rho);
                types.hashF64(&hasher, w.p);
                types.hashF64(&hasher, w.vx);
                types.hashF64(&hasher, w.vy);
                types.hashF64(&hasher, w.bx);
                types.hashF64(&hasher, w.by);
                types.hashF64(&hasher, jz);
            }
        }
    }

    const max_div = ct.maxDivB(g, dx, dy);
    types.hashF64(&hasher, total_mass);
    types.hashF64(&hasher, ke_sum);
    types.hashF64(&hasher, me_sum);
    types.hashF64(&hasher, ie_sum);
    types.hashF64(&hasher, hel_sum);
    types.hashF64(&hasher, jz2_sum);

    return .{
        .total_mass = total_mass,
        .kinetic_energy = ke_sum,
        .magnetic_energy = me_sum,
        .internal_energy = ie_sum,
        .cross_helicity = hel_sum,
        .current_enstrophy = jz2_sum,
        .max_div_b = max_div,
        .field_hash = hasher.final(),
    };
}
