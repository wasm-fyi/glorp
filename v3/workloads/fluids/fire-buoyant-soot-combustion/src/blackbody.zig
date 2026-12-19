const std = @import("std");
const g = @import("grid.zig");

const NX = g.NX;
const NY = g.NY;
const DX = g.DX;
const FireGrid = g.FireGrid;

pub const RadianceMetrics = struct {
    total_r: f32,
    total_g: f32,
    total_b: f32,
    flame_area: f32,
    peak_temp: f32,
    soot_mass: f32,
};

/// Planck blackbody spectral emission at wavelength lambda_m (meters) and temperature T (K)
inline fn planckBand(temp_k: f32, c2_over_lambda: f32, norm: f32) f32 {
    if (temp_k < 520.0) {
        @branchHint(.likely);
        return 0.0;
    }
    const x = std.math.clamp(c2_over_lambda / temp_k, 0.5, 45.0);
    return norm / (@exp(x) - 1.0);
}

/// Integrate volumetric blackbody fire radiance + blue-core CH chemiluminescence
/// and Beer-Lambert soot absorption across horizontal camera rays.
pub fn integrateVolumetricRadiance(grid: *const FireGrid) RadianceMetrics {
    // Second radiation constant c2 = h*c/k_B = 0.014388 m*K
    const c2_r: f32 = 0.014388 / 650.0e-9; // 650 nm red
    const c2_g: f32 = 0.014388 / 550.0e-9; // 550 nm green
    const c2_b: f32 = 0.014388 / 450.0e-9; // 450 nm blue

    const sigma_soot: f32 = 18.0;
    var sum_r: f32 = 0.0;
    var sum_g: f32 = 0.0;
    var sum_b: f32 = 0.0;
    var flame_area: f32 = 0.0;
    var peak_temp: f32 = 0.0;
    var soot_mass: f32 = 0.0;

    for (0..NY) |j| {
        var trans: f32 = 1.0;
        var ray_r: f32 = 0.0;
        var ray_g: f32 = 0.0;
        var ray_b: f32 = 0.0;

        for (0..NX) |i| {
            const k = FireGrid.cIdx(i, j);
            const T = grid.temp[k];
            const S = grid.soot[k];
            const phi = grid.phi[k];

            if (T > peak_temp) peak_temp = T;
            soot_mass += S * DX * DX;
            if (phi <= 0.0) flame_area += DX * DX;

            // Incandescent soot blackbody emission
            const soot_emit = 0.15 + 0.85 * S;
            var er = soot_emit * planckBand(T, c2_r, 8500.0);
            var eg = soot_emit * planckBand(T, c2_g, 24000.0);
            var eb = soot_emit * planckBand(T, c2_b, 95000.0);

            // Thin-flame blue inner-core chemiluminescence (CH* / C2* bands near phi = 0)
            if (@abs(phi) < 1.5 * DX) {
                const band = 1.0 - @abs(phi) / (1.5 * DX);
                eb += 0.65 * band;
                eg += 0.18 * band;
                er += 0.04 * band;
            }

            // Beer-Lambert optical attenuation through soot
            const step_tau = @exp(-sigma_soot * S * DX);
            ray_r += trans * er * DX;
            ray_g += trans * eg * DX;
            ray_b += trans * eb * DX;
            trans *= step_tau;
        }

        sum_r += ray_r;
        sum_g += ray_g;
        sum_b += ray_b;
    }

    return .{
        .total_r = sum_r,
        .total_g = sum_g,
        .total_b = sum_b,
        .flame_area = flame_area,
        .peak_temp = peak_temp,
        .soot_mass = soot_mass,
    };
}
