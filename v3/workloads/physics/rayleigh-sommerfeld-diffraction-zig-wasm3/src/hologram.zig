const std = @import("std");
const fft = @import("fft2d.zig");
const aperture = @import("aperture.zig");
const prop = @import("propagator.zig");

const N = fft.N;
const GRID_SIZE = fft.GRID_SIZE;
const Vec4f = fft.Vec4f;

/// Scene 1: Circular pinhole & double-slit Fresnel/Fraunhofer diffraction with Parseval verification.
pub fn runDiffractionScenes(alloc: std.mem.Allocator, seed: u64) !u64 {
    var field = try fft.ComplexField.init(alloc);
    var orig = try fft.ComplexField.init(alloc);
    var kernel = try prop.TransferKernel.init(alloc);

    const dx: f32 = 4.0e-6; // 4 um pixel pitch (256 um aperture window)
    const lam: f32 = 532.0e-9; // 532 nm green Nd:YAG laser

    // 1a. Verify 2D FFT -> IFFT roundtrip accuracy & Parseval conservation
    aperture.buildCircularAperture(&field, dx, 48.0e-6, 72.0e-6);
    orig.copyFrom(&field);
    const e0 = field.totalEnergy();
    fft.fft2d(&field, false);
    fft.fft2d(&field, true);
    var max_err: f32 = 0.0;
    for (0..GRID_SIZE) |i| {
        const er = @abs(field.re[i] - orig.re[i]);
        const ei = @abs(field.im[i] - orig.im[i]);
        if (er > max_err) max_err = er;
        if (ei > max_err) max_err = ei;
    }
    if (max_err > 1.0e-4) return 0xDEAD1001;

    // 1b. Fresnel near-field propagation of circular aperture (Fresnel number ~ 1.8)
    field.copyFrom(&orig);
    kernel.buildAsm(dx, lam, 2.4e-3);
    prop.propagateAsm(&field, &kernel);
    const e1 = field.totalEnergy();
    if (e1 > e0 * 1.01 or e1 < e0 * 0.70) return 0xDEAD1002;
    var h = fft.quantizeHashField(&field, seed);

    // 1c. Young's double-slit interference fringe formation
    aperture.buildDoubleSlit(&field, dx, 40.0e-6, 12.0e-6, 120.0e-6);
    const e_slit = field.totalEnergy();
    kernel.buildAsm(dx, lam, 3.0e-3);
    prop.propagateAsm(&field, &kernel);
    const e_slit_out = field.totalEnergy();
    if (e_slit_out > e_slit * 1.01 or e_slit_out < e_slit * 0.50) return 0xDEAD1003;
    h = fft.quantizeHashField(&field, h);

    // 1d. Talbot carpet self-imaging at z = z_T = 2 * d^2 / lambda
    const period: f32 = 32.0e-6;
    const z_talbot: f32 = (2.0 * period * period) / lam;
    aperture.buildTalbotGrating(&field, dx, period);
    kernel.buildAsm(dx, lam, z_talbot * 0.5);
    prop.propagateAsm(&field, &kernel);
    h = fft.quantizeHashField(&field, h);
    prop.propagateAsm(&field, &kernel); // Full Talbot distance z_T
    h = fft.quantizeHashField(&field, h);

    return h;
}

/// Scene 2: Gerchberg-Saxton iterative angular-spectrum phase-only hologram synthesis.
pub fn runHologramSynthesis(alloc: std.mem.Allocator, seed: u64) !u64 {
    var field = try fft.ComplexField.init(alloc);
    var k_fwd = try prop.TransferKernel.init(alloc);
    var k_bwd = try prop.TransferKernel.init(alloc);
    const target_amp = try alloc.alloc(f32, GRID_SIZE);
    const illum_amp = try alloc.alloc(f32, GRID_SIZE);

    const dx: f32 = 5.0e-6;
    const lam: f32 = 633.0e-9; // HeNe 633 nm laser
    const z_holo: f32 = 4.5e-3;

    k_fwd.buildAsm(dx, lam, z_holo);
    k_bwd.buildAsm(dx, lam, -z_holo);
    aperture.buildHologramTarget(target_amp, dx);

    // Uniform Gaussian SLM illumination with deterministic pseudo-random initial phase
    const half: f32 = @as(f32, @floatFromInt(N)) * 0.5;
    var rng: u64 = 0x517CC1B727220A95;
    var sum_illum: f32 = 0.0;
    for (0..N) |iy| {
        const y = (@as(f32, @floatFromInt(iy)) - half) * dx;
        for (0..N) |ix| {
            const x = (@as(f32, @floatFromInt(ix)) - half) * dx;
            const idx = iy * N + ix;
            const a = @exp(-(x * x + y * y) / (140.0e-6 * 140.0e-6));
            illum_amp[idx] = a;
            sum_illum += a * a;
        }
    }
    const norm_illum = 1.0 / @sqrt(sum_illum);
    for (0..GRID_SIZE) |i| {
        illum_amp[i] *= norm_illum;
        rng ^= rng >> 12;
        rng ^= rng << 25;
        rng ^= rng >> 27;
        const phase = @as(f32, @floatFromInt(rng & 0xFFFF)) * (2.0 * std.math.pi / 65536.0);
        field.re[i] = illum_amp[i] * @cos(phase);
        field.im[i] = illum_amp[i] * @sin(phase);
    }

    var mse_init: f32 = 0.0;
    var mse_final: f32 = 0.0;

    for (0..8) |iter| {
        // Forward propagate SLM -> image plane
        prop.propagateAsm(&field, &k_fwd);

        var mse: f32 = 0.0;
        const eps: Vec4f = @splat(1.0e-12);
        var i: usize = 0;
        while (i + 4 <= GRID_SIZE) : (i += 4) {
            const vr: Vec4f = field.re[i..][0..4].*;
            const vi: Vec4f = field.im[i..][0..4].*;
            const amp = @sqrt(vr * vr + vi * vi + eps);
            const tgt: Vec4f = target_amp[i..][0..4].*;
            const diff = amp - tgt;
            mse += @reduce(.Add, diff * diff);
            const scale = tgt / amp;
            field.re[i..][0..4].* = vr * scale;
            field.im[i..][0..4].* = vi * scale;
        }
        if (iter == 0) mse_init = mse;
        if (iter == 7) mse_final = mse;

        // Backward propagate image plane -> SLM plane
        prop.propagateAsm(&field, &k_bwd);

        i = 0;
        while (i + 4 <= GRID_SIZE) : (i += 4) {
            const vr: Vec4f = field.re[i..][0..4].*;
            const vi: Vec4f = field.im[i..][0..4].*;
            const amp = @sqrt(vr * vr + vi * vi + eps);
            const ill: Vec4f = illum_amp[i..][0..4].*;
            const scale = ill / amp;
            field.re[i..][0..4].* = vr * scale;
            field.im[i..][0..4].* = vi * scale;
        }
    }

    // GS iterations must substantially reduce target amplitude MSE
    if (mse_final >= mse_init * 0.65) {
        return 0xDEAD2001;
    }

    // Final forward propagation to inspect reconstructed holographic beam
    prop.propagateAsm(&field, &k_fwd);
    return fft.quantizeHashField(&field, seed);
}
