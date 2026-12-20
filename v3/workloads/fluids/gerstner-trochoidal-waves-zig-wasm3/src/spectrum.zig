const std = @import("std");

pub const NUM_WAVES: usize = 8;
pub const GRAVITY: f64 = 9.80665;

pub const WaveComponent = struct {
    dir_x: f64,
    dir_y: f64,
    amplitude: f64,
    steepness_q: f64,
    k: f64,
    omega: f64,
    phase: f64,
    group_vel: f64,
};

pub const WaveTrain = struct {
    depth: f64,
    waves: [NUM_WAVES]WaveComponent,
};

fn makeComponent(angle_rad: f64, wavelength: f64, amplitude: f64, steepness_q: f64, phase: f64, depth: f64) WaveComponent {
    const dx = std.math.cos(angle_rad);
    const dy = std.math.sin(angle_rad);
    const k = (2.0 * std.math.pi) / wavelength;
    const kh = k * depth;
    const tanh_kh = std.math.tanh(@min(kh, 20.0));
    const omega = std.math.sqrt(GRAVITY * k * tanh_kh);
    const sinh_2kh = if (kh > 10.0) 1e9 else std.math.sinh(2.0 * kh);
    const n_disp = 0.5 * (1.0 + (2.0 * kh) / sinh_2kh);
    const group_vel = (omega / k) * n_disp;

    return .{
        .dir_x = dx,
        .dir_y = dy,
        .amplitude = amplitude,
        .steepness_q = steepness_q,
        .k = k,
        .omega = omega,
        .phase = phase,
        .group_vel = group_vel,
    };
}

pub fn buildSeaState(kind: usize) WaveTrain {
    if (kind == 0) {
        // Deep-water Atlantic swell (8 octaves)
        const depth: f64 = 200.0;
        return .{
            .depth = depth,
            .waves = .{
                makeComponent(0.20, 120.0, 1.35, 0.52, 0.1, depth),
                makeComponent(0.38, 84.0, 0.92, 0.48, 1.2, depth),
                makeComponent(-0.15, 58.0, 0.58, 0.44, 2.3, depth),
                makeComponent(0.55, 38.0, 0.36, 0.40, 0.7, depth),
                makeComponent(-0.32, 24.0, 0.21, 0.36, 3.1, depth),
                makeComponent(0.12, 16.0, 0.13, 0.32, 4.4, depth),
                makeComponent(-0.48, 10.5, 0.08, 0.28, 1.9, depth),
                makeComponent(0.70, 6.8, 0.045, 0.24, 5.2, depth),
            },
        };
    } else if (kind == 1) {
        // Intermediate-depth cross-sea (intersecting swell + wind waves)
        const depth: f64 = 36.0;
        return .{
            .depth = depth,
            .waves = .{
                makeComponent(0.10, 95.0, 1.10, 0.58, 0.4, depth),
                makeComponent(1.18, 72.0, 0.88, 0.56, 1.7, depth),
                makeComponent(-0.25, 48.0, 0.52, 0.50, 2.9, depth),
                makeComponent(1.35, 34.0, 0.35, 0.46, 0.8, depth),
                makeComponent(0.45, 22.0, 0.22, 0.42, 4.0, depth),
                makeComponent(-0.85, 14.0, 0.14, 0.38, 2.1, depth),
                makeComponent(0.95, 9.2, 0.085, 0.32, 5.5, depth),
                makeComponent(-0.10, 5.8, 0.048, 0.28, 3.4, depth),
            },
        };
    } else {
        // Shoaling storm waves with near-breaking Jacobian compression
        const depth: f64 = 12.0;
        return .{
            .depth = depth,
            .waves = .{
                makeComponent(0.05, 64.0, 2.25, 0.95, 0.0, depth),
                makeComponent(0.24, 44.0, 1.48, 0.92, 1.1, depth),
                makeComponent(-0.15, 30.0, 0.96, 0.88, 2.2, depth),
                makeComponent(0.38, 20.0, 0.60, 0.82, 0.5, depth),
                makeComponent(-0.30, 13.5, 0.36, 0.75, 3.6, depth),
                makeComponent(0.15, 9.0, 0.22, 0.68, 4.8, depth),
                makeComponent(-0.42, 6.0, 0.12, 0.60, 1.4, depth),
                makeComponent(0.55, 4.0, 0.068, 0.52, 2.7, depth),
            },
        };
    }
}
