const std = @import("std");
const fft = @import("fft2d.zig");

const N = fft.N;
const GRID_SIZE = fft.GRID_SIZE;
const Vec4f = fft.Vec4f;

pub const TransferKernel = struct {
    hr: []f32,
    hi: []f32,

    pub fn init(alloc: std.mem.Allocator) !TransferKernel {
        return .{
            .hr = try alloc.alloc(f32, GRID_SIZE),
            .hi = try alloc.alloc(f32, GRID_SIZE),
        };
    }

    /// Precomputes Band-Limited Angular Spectrum Rayleigh-Sommerfeld transfer function:
    /// H(fx, fy, z) = exp(i * 2*pi*z * sqrt(1/lambda^2 - fx^2 - fy^2))
    /// with evanescent decay when fx^2 + fy^2 > 1/lambda^2 and Matsushima band-limit cutoff.
    pub fn buildAsm(self: *TransferKernel, dx: f32, wavelength: f32, z: f32) void {
        const l_span: f32 = @as(f32, @floatFromInt(N)) * dx;
        const df: f32 = 1.0 / l_span;
        const inv_lam2: f32 = 1.0 / (wavelength * wavelength);
        const two_pi_z: f32 = 2.0 * std.math.pi * z;

        // Band-limited angular spectrum limit: f_limit = 1 / (lambda * sqrt(1 + (2*z / L)^2))
        const ratio = (2.0 * @abs(z)) / l_span;
        const f_lim = 1.0 / (wavelength * @sqrt(1.0 + ratio * ratio));
        const f_lim2 = f_lim * f_lim;

        for (0..N) |iy| {
            const ky_i: i32 = if (iy < N / 2) @intCast(iy) else @as(i32, @intCast(iy)) - @as(i32, N);
            const fy = @as(f32, @floatFromInt(ky_i)) * df;
            const fy2 = fy * fy;
            for (0..N) |ix| {
                const kx_i: i32 = if (ix < N / 2) @intCast(ix) else @as(i32, @intCast(ix)) - @as(i32, N);
                const fx = @as(f32, @floatFromInt(kx_i)) * df;
                const f2 = fx * fx + fy2;
                const idx = iy * N + ix;

                if (f2 > f_lim2) {
                    self.hr[idx] = 0.0;
                    self.hi[idx] = 0.0;
                } else if (f2 <= inv_lam2) {
                    const fz = @sqrt(inv_lam2 - f2);
                    const phase = two_pi_z * fz;
                    self.hr[idx] = @cos(phase);
                    self.hi[idx] = @sin(phase);
                } else {
                    const gamma = @sqrt(f2 - inv_lam2);
                    const atten = @exp(-@abs(two_pi_z) * gamma);
                    self.hr[idx] = atten;
                    self.hi[idx] = 0.0;
                }
            }
        }
    }
};

/// Propagates complex optical field by distance z using 2D FFT Angular Spectrum Method.
pub fn propagateAsm(field: *fft.ComplexField, kernel: *const TransferKernel) void {
    fft.fft2d(field, false);

    // 4-wide SIMD complex multiplication U_hat *= H
    var i: usize = 0;
    while (i + 4 <= GRID_SIZE) : (i += 4) {
        const ur: Vec4f = field.re[i..][0..4].*;
        const ui: Vec4f = field.im[i..][0..4].*;
        const hr: Vec4f = kernel.hr[i..][0..4].*;
        const hi: Vec4f = kernel.hi[i..][0..4].*;

        field.re[i..][0..4].* = ur * hr - ui * hi;
        field.im[i..][0..4].* = ur * hi + ui * hr;
    }

    fft.fft2d(field, true);
}
