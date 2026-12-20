const std = @import("std");
const fft = @import("fft2d.zig");

const N = fft.N;

/// Gaussian laser beam illuminating a smooth circular pinhole aperture.
pub fn buildCircularAperture(field: *fft.ComplexField, dx: f32, radius: f32, waist: f32) void {
    const half: f32 = @as(f32, @floatFromInt(N)) * 0.5;
    const inv_w2: f32 = 1.0 / (waist * waist);
    for (0..N) |iy| {
        const y = (@as(f32, @floatFromInt(iy)) - half) * dx;
        for (0..N) |ix| {
            const x = (@as(f32, @floatFromInt(ix)) - half) * dx;
            const r = @sqrt(x * x + y * y);
            const idx = iy * N + ix;
            if (r <= radius + dx * 0.5) {
                var edge: f32 = 1.0;
                if (r > radius - dx * 0.5) {
                    edge = 0.5 - (r - radius) / dx;
                    edge = std.math.clamp(edge, 0.0, 1.0);
                }
                const gauss = @exp(-(x * x + y * y) * inv_w2);
                field.re[idx] = edge * gauss;
                field.im[idx] = 0.0;
            } else {
                field.re[idx] = 0.0;
                field.im[idx] = 0.0;
            }
        }
    }
}

/// Young's double-slit diffraction mask illuminated by collimated plane wave.
pub fn buildDoubleSlit(field: *fft.ComplexField, dx: f32, slit_sep: f32, slit_w: f32, slit_h: f32) void {
    const half: f32 = @as(f32, @floatFromInt(N)) * 0.5;
    const half_sep = slit_sep * 0.5;
    const half_w = slit_w * 0.5;
    const half_h = slit_h * 0.5;
    for (0..N) |iy| {
        const y = (@as(f32, @floatFromInt(iy)) - half) * dx;
        for (0..N) |ix| {
            const x = (@as(f32, @floatFromInt(ix)) - half) * dx;
            const idx = iy * N + ix;
            const in_y = @abs(y) <= half_h;
            const in_s1 = @abs(x - half_sep) <= half_w;
            const in_s2 = @abs(x + half_sep) <= half_w;
            if (in_y and (in_s1 or in_s2)) {
                field.re[idx] = 1.0;
                field.im[idx] = 0.0;
            } else {
                field.re[idx] = 0.0;
                field.im[idx] = 0.0;
            }
        }
    }
}

/// Periodic sinusoidal phase/amplitude grating for Fresnel Talbot self-imaging.
pub fn buildTalbotGrating(field: *fft.ComplexField, dx: f32, period: f32) void {
    const k_g = 2.0 * std.math.pi / period;
    const half: f32 = @as(f32, @floatFromInt(N)) * 0.5;
    for (0..N) |iy| {
        const y = (@as(f32, @floatFromInt(iy)) - half) * dx;
        for (0..N) |ix| {
            const x = (@as(f32, @floatFromInt(ix)) - half) * dx;
            const idx = iy * N + ix;
            const env = @exp(-(x * x + y * y) / (period * period * 6.0));
            const mod = 0.5 + 0.5 * @cos(k_g * x);
            field.re[idx] = env * mod;
            field.im[idx] = 0.0;
        }
    }
}

/// Synthesizes target intensity image (asymmetric ring + crosshair) for holographic phase retrieval.
pub fn buildHologramTarget(target_amp: []f32, dx: f32) void {
    const half: f32 = @as(f32, @floatFromInt(N)) * 0.5;
    const span: f32 = @as(f32, @floatFromInt(N)) * dx;
    const r_ring = span * 0.22;
    const ring_w = span * 0.045;
    var sum_sq: f32 = 0.0;
    for (0..N) |iy| {
        const y = (@as(f32, @floatFromInt(iy)) - half) * dx;
        for (0..N) |ix| {
            const x = (@as(f32, @floatFromInt(ix)) - half) * dx;
            const r = @sqrt(x * x + y * y);
            var val: f32 = 0.0;
            if (@abs(r - r_ring) <= ring_w) {
                val = 1.0;
            }
            if ((@abs(x - span * 0.06) <= ring_w * 0.6 and @abs(y) <= r_ring * 0.7) or
                (@abs(y + span * 0.04) <= ring_w * 0.6 and @abs(x) <= r_ring * 0.7))
            {
                val = 1.0;
            }
            target_amp[iy * N + ix] = val;
            sum_sq += val * val;
        }
    }
    const norm = if (sum_sq > 0.0) 1.0 / @sqrt(sum_sq) else 1.0;
    for (target_amp) |*v| {
        v.* *= norm;
    }
}
