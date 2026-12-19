const std = @import("std");
const cs = @import("complex_simd.zig");
const la = @import("linalg_svd.zig");
const mps_mod = @import("mps.zig");
const C64 = cs.C64;
const MPS = mps_mod.MPS;

pub const SpinChainParams = struct {
    j_xy: f64,
    j_z: f64,
    h_x: f64,
    h_z: f64,
};

/// Build exact 4x4 real symmetric two-site bond Hamiltonian h_{i, i+1}
/// with boundary weights (wl, wr) so single-site fields are counted exactly once per site:
///   h = J_xy (Sx*Sx + Sy*Sy) + J_z (Sz*Sz) + h_x (wl*Sx*I + wr*I*Sx) + h_z (wl*Sz*I + wr*I*Sz)
/// Basis order: |00>=|uu>, |01>=|ud>, |10>=|du>, |11>=|dd>.
pub fn buildTwoSiteHam(params: SpinChainParams, wl: f64, wr: f64) [16]f64 {
    var h: [16]f64 = @splat(0.0);

    // J_z * Sz (x) Sz: diagonal (+1/4, -1/4, -1/4, +1/4)
    h[0 * 4 + 0] += 0.25 * params.j_z;
    h[1 * 4 + 1] -= 0.25 * params.j_z;
    h[2 * 4 + 2] -= 0.25 * params.j_z;
    h[3 * 4 + 3] += 0.25 * params.j_z;

    // J_xy * (Sx (x) Sx + Sy (x) Sy) = (J_xy / 2) * (S+ S- + S- S+): couples |01> <-> |10>
    h[1 * 4 + 2] += 0.5 * params.j_xy;
    h[2 * 4 + 1] += 0.5 * params.j_xy;

    // Longitudinal field h_z * (wl * Sz (x) I + wr * I (x) Sz)
    const hzl = 0.5 * wl * params.h_z;
    const hzr = 0.5 * wr * params.h_z;
    h[0 * 4 + 0] += hzl + hzr;
    h[1 * 4 + 1] += hzl - hzr;
    h[2 * 4 + 2] += -hzl + hzr;
    h[3 * 4 + 3] += -hzl - hzr;

    // Transverse field h_x * (wl * Sx (x) I + wr * I (x) Sx)
    const hxl = 0.5 * wl * params.h_x;
    const hxr = 0.5 * wr * params.h_x;
    // Sx (x) I flips bit 0: 0<->2, 1<->3
    h[0 * 4 + 2] += hxl;
    h[2 * 4 + 0] += hxl;
    h[1 * 4 + 3] += hxl;
    h[3 * 4 + 1] += hxl;
    // I (x) Sx flips bit 1: 0<->1, 2<->3
    h[0 * 4 + 1] += hxr;
    h[1 * 4 + 0] += hxr;
    h[2 * 4 + 3] += hxr;
    h[3 * 4 + 2] += hxr;

    return h;
}

/// Precomputed symmetric 2nd-order Suzuki-Trotter half-step gates exp((step_coeff / 2) * h_{i, i+1})
/// for all bonds i = 0 .. L-2.
/// A full 2nd-order symmetric sweeping Trotter step applies:
///   (prod_{i=0}^{L-2} U_i(dt/2) [absorb_right]) * (prod_{i=L-2}^{0} U_i(dt/2) [absorb_left])
/// which is exact to O(dt^3) AND keeps the MPS orthogonality center strictly at the active bond!
pub const TrotterGates = struct {
    l: usize,
    gates: [mps_mod.MAX_L][16]C64,

    pub fn build(l: usize, params: SpinChainParams, step_coeff: C64) TrotterGates {
        var tg: TrotterGates = undefined;
        tg.l = l;
        const half_coeff = step_coeff.scale(0.5);
        for (0..l - 1) |i| {
            const wl: f64 = if (i == 0) 1.0 else 0.5;
            const wr: f64 = if (i == l - 2) 1.0 else 0.5;
            const h_mat = buildTwoSiteHam(params, wl, wr);
            tg.gates[i] = la.expm4x4(h_mat, half_coeff);
        }
        return tg;
    }
};

/// Execute a single symmetric 2nd-order Suzuki-Trotter sweep keeping exact canonical form:
///   Forward sweep i = 0 .. L-2 (dt/2, absorb_right) -> Backward sweep i = L-2 .. 0 (dt/2, absorb_left)
pub fn trotterStep2ndOrder(
    mps: *MPS,
    scratch: *std.heap.FixedBufferAllocator,
    tg: *const TrotterGates,
) !void {
    const l = mps.l;
    // Left-to-right half-step sweep (orthogonality center moves 0 -> L-1)
    for (0..l - 1) |i| {
        try mps.applyTwoSiteGate(scratch, i, &tg.gates[i], true);
    }
    // Right-to-left half-step sweep (orthogonality center returns L-1 -> 0)
    var i: usize = l - 1;
    while (i > 0) {
        i -= 1;
        try mps.applyTwoSiteGate(scratch, i, &tg.gates[i], false);
    }
}

pub const TebdCoolingResult = struct {
    final_energy: f64,
    mid_entropy: f64,
    trunc_err: f64,
};

/// Imaginary-Time TEBD (iTEBD) Ground-State Cooling with two-stage annealing schedule:
/// Stage 1: coarse dtau = 0.14 (14 steps), Stage 2: fine dtau = 0.04 (12 steps)
pub fn runImaginaryTimeTEBD(
    mps: *MPS,
    scratch: *std.heap.FixedBufferAllocator,
    params: SpinChainParams,
) !TebdCoolingResult {
    const g_coarse = TrotterGates.build(mps.l, params, C64.fromReal(-0.14));
    for (0..14) |_| {
        try trotterStep2ndOrder(mps, scratch, &g_coarse);
    }
    const g_fine = TrotterGates.build(mps.l, params, C64.fromReal(-0.04));
    for (0..12) |_| {
        try trotterStep2ndOrder(mps, scratch, &g_fine);
    }

    const energy = mps.totalEnergy(params.j_xy, params.j_z, params.h_x, params.h_z);
    const mid_ent = mps.entanglementEntropy((mps.l - 1) / 2);
    return .{
        .final_energy = energy,
        .mid_entropy = mid_ent,
        .trunc_err = mps.total_trunc_err,
    };
}

pub const QuenchTelemetry = struct {
    e_initial: f64,
    e_final: f64,
    max_mid_entropy: f64,
    final_mid_entropy: f64,
    mag_z: [mps_mod.MAX_L]f64,
    corr_zz_center: f64,
    norm_final: f64,
};

/// Real-Time Unitary Quantum Quench TEBD from Domain-Wall State under XXZ + transverse field.
/// Evolves by U(dt) = exp(-i * dt * H) for `n_steps` 2nd-order Suzuki-Trotter steps.
pub fn runRealTimeQuenchTEBD(
    mps: *MPS,
    scratch: *std.heap.FixedBufferAllocator,
    params: SpinChainParams,
    dt: f64,
    n_steps: usize,
) !QuenchTelemetry {
    mps.setDomainWallState();
    const e0 = mps.totalEnergy(params.j_xy, params.j_z, params.h_x, params.h_z);

    const gates = TrotterGates.build(mps.l, params, C64.init(0.0, -dt));
    const mid_bond = (mps.l - 1) / 2;
    var max_ent: f64 = 0.0;

    for (0..n_steps) |_| {
        try trotterStep2ndOrder(mps, scratch, &gates);
        const s_mid = mps.entanglementEntropy(mid_bond);
        if (s_mid > max_ent) max_ent = s_mid;
    }

    const ef = mps.totalEnergy(params.j_xy, params.j_z, params.h_x, params.h_z);
    const sz = [4]C64{ C64.fromReal(0.5), C64.zero, C64.zero, C64.fromReal(-0.5) };
    var mag_z: [mps_mod.MAX_L]f64 = @splat(0.0);
    for (0..mps.l) |i| {
        mag_z[i] = mps.expectOneSite(i, &sz);
    }
    const corr = mps.expectTwoSite(mid_bond, &sz, mid_bond + 1, &sz);
    return .{
        .e_initial = e0,
        .e_final = ef,
        .max_mid_entropy = max_ent,
        .final_mid_entropy = mps.entanglementEntropy(mid_bond),
        .mag_z = mag_z,
        .corr_zz_center = corr,
        .norm_final = mps.normSquared(),
    };
}
