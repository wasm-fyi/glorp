const std = @import("std");
const cs = @import("complex_simd.zig");
const mps_mod = @import("mps.zig");
const tebd = @import("tebd.zig");
const dmrg = @import("dmrg.zig");
const C64 = cs.C64;
const MPS = mps_mod.MPS;

/// Static linear-memory arenas in wasm64 memory (reset on every benchmark() call -> 0 leaks, 100% idempotent)
var main_arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;
var scratch_arena_buf: [2 * 1024 * 1024]u8 align(16) = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

/// Quantize physical observable to 1e7 fixed-point integer so cross-engine FMA/rounding
/// variations at 1e-15 ULP cannot perturb the deterministic verification checksum.
fn quantF64(x: f64) u64 {
    const scaled = @round(x * 1.0e7);
    const signed: i64 = @intFromFloat(scaled);
    return @bitCast(signed);
}

export fn benchmark() u64 {
    var main_fba = std.heap.FixedBufferAllocator.init(&main_arena_buf);
    var scratch_fba = std.heap.FixedBufferAllocator.init(&scratch_arena_buf);
    const alloc = main_fba.allocator();

    const l: usize = 10;
    const chi_max: usize = 12;

    var mps = MPS.init(alloc, l, chi_max) catch return 0xDEAD0001;
    var h: u64 = 0xcbf29ce484222325;

    // =========================================================================
    // Phase 1: Imaginary-Time TEBD Cooling of L=10 Isotropic Antiferromagnetic
    //          Heisenberg Spin-1/2 Chain (J_xy = 1.0, J_z = 1.0, h = 0)
    // =========================================================================
    const heis_params = tebd.SpinChainParams{
        .j_xy = 1.0,
        .j_z = 1.0,
        .h_x = 0.0,
        .h_z = 0.0,
    };
    mps.setNeelState();
    const tebd_res = tebd.runImaginaryTimeTEBD(&mps, &scratch_fba, heis_params) catch return 0xDEAD0002;

    // Verify cooling lowered energy substantially below Neel energy (-9 * 0.25 = -2.25)
    if (tebd_res.final_energy > -4.15 or tebd_res.mid_entropy < 0.4) {
        return 0xDEAD0003;
    }
    h = fnv64(h, quantF64(tebd_res.final_energy));
    h = fnv64(h, quantF64(tebd_res.mid_entropy));

    // =========================================================================
    // Phase 2: Two-Site Variational MPO-DMRG Sweeps (Exact L=10 E0 = -4.2580352)
    // =========================================================================
    const dmrg_res = dmrg.runTwoSiteDMRG(alloc, &scratch_fba, &mps, heis_params, 2) catch return 0xDEAD0004;

    // Verify exact finite-size ground state energy for L=10 open Heisenberg chain:
    // Known exact ED value: E0(L=10) = -4.258035207282885
    if (dmrg_res.ground_energy > -4.250 or dmrg_res.ground_energy < -4.260) {
        return 0xDEAD0005;
    }
    if (dmrg_res.ground_energy > tebd_res.final_energy + 1.0e-5) {
        return 0xDEAD0006;
    }
    h = fnv64(h, quantF64(dmrg_res.ground_energy));
    h = fnv64(h, quantF64(dmrg_res.mid_entropy));

    // Measure ground-state antiferromagnetic spin-spin correlations <S_0^z S_j^z>
    const sz = [4]C64{ C64.fromReal(0.5), C64.zero, C64.zero, C64.fromReal(-0.5) };
    for (1..l) |j| {
        const cij = mps.expectTwoSite(0, &sz, j, &sz);
        h = fnv64(h, quantF64(cij));
    }
    for (0..l - 1) |b| {
        h = fnv64(h, quantF64(mps.entanglementEntropy(b)));
    }

    // =========================================================================
    // Phase 3: Real-Time Unitary Quantum Quench TEBD from Domain Wall State
    //          XXZ + Transverse Field (J_xy = 1.0, J_z = 0.5, h_x = 0.15)
    // =========================================================================
    const xxz_params = tebd.SpinChainParams{
        .j_xy = 1.0,
        .j_z = 0.5,
        .h_x = 0.15,
        .h_z = 0.0,
    };
    const quench = tebd.runRealTimeQuenchTEBD(&mps, &scratch_fba, xxz_params, 0.08, 20) catch return 0xDEAD0007;

    // Verify unitarity (norm == 1), energy conservation, and light-cone entanglement growth
    if (@abs(quench.norm_final - 1.0) > 1.0e-4) {
        return 0xDEAD0008;
    }
    if (@abs(quench.e_final - quench.e_initial) > 0.05) {
        return 0xDEAD0009;
    }
    if (quench.max_mid_entropy < 0.25) {
        return 0xDEAD000A;
    }

    h = fnv64(h, quantF64(quench.e_initial));
    h = fnv64(h, quantF64(quench.e_final));
    h = fnv64(h, quantF64(quench.max_mid_entropy));
    h = fnv64(h, quantF64(quench.final_mid_entropy));
    h = fnv64(h, quantF64(quench.corr_zz_center));
    for (0..l) |i| {
        h = fnv64(h, quantF64(quench.mag_z[i]));
    }
    h = fnv64(h, mps.svd_count);

    return h;
}
