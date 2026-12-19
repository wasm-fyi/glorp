const std = @import("std");
const fft = @import("fft2d.zig");

const N = fft.N;
const N_PIXELS = fft.N_PIXELS;

pub fn synthesizeTruth(truth: []f32) void {
    for (0..N) |y| {
        const fy: f32 = @floatFromInt(y);
        for (0..N) |x| {
            const fx: f32 = @floatFromInt(x);
            var val: f32 = 0.04;

            // Smooth elliptical nebula / cell body
            const dx0 = (fx - 54.0) / 22.0;
            const dy0 = (fy - 62.0) / 14.0;
            const r0 = dx0 * dx0 + dy0 * dy0;
            val += 0.52 * @exp(-r0 * 1.4);

            // Bright point sources (stars / fluorophores)
            const stars = [_][3]f32{
                .{ 28.0, 32.0, 1.35 },
                .{ 86.0, 38.0, 1.15 },
                .{ 92.0, 84.0, 1.45 },
                .{ 42.0, 96.0, 0.95 },
                .{ 66.0, 56.0, 1.25 },
            };
            for (stars) |st| {
                const sx = fx - st[0];
                const sy = fy - st[1];
                val += st[2] * @exp(-(sx * sx + sy * sy) * 0.35);
            }

            // Sharp resolution bar target in upper-right quadrant
            if (x >= 76 and x < 114 and y >= 18 and y < 44) {
                if (((x - 76) / 4) % 2 == 0) {
                    val += 0.65;
                }
            }

            // Concentric ring target
            const rx = fx - 42.0;
            const ry = fy - 88.0;
            const rad = @sqrt(rx * rx + ry * ry);
            if (@abs(rad - 14.0) < 1.6) {
                val += 0.72;
            }

            truth[y * N + x] = val;
        }
    }
}

pub fn buildPsfSpectrum(
    psf_re: []f32,
    psf_im: []f32,
    col_re: []f32,
    col_im: []f32,
) void {
    @memset(psf_re, 0.0);
    @memset(psf_im, 0.0);

    // Combined angled motion blur (length ~7 px at 26 deg) + Gaussian defocus (sigma=1.35)
    var sum: f32 = 0.0;
    const rad: isize = 7;
    const cos_a: f32 = 0.898794;
    const sin_a: f32 = 0.438371;
    var dy: isize = -rad;
    while (dy <= rad) : (dy += 1) {
        var dx: isize = -rad;
        while (dx <= rad) : (dx += 1) {
            const fx: f32 = @floatFromInt(dx);
            const fy: f32 = @floatFromInt(dy);
            const along = fx * cos_a + fy * sin_a;
            const perp = -fx * sin_a + fy * cos_a;
            const motion = @exp(-(along * along) / (2.0 * 3.2 * 3.2));
            const defocus = @exp(-(perp * perp) / (2.0 * 1.15 * 1.15));
            const w = motion * defocus;

            // ifftshift into periodic [0, N) coordinates
            const sx: usize = @intCast(@mod(dx, @as(isize, N)));
            const sy: usize = @intCast(@mod(dy, @as(isize, N)));
            psf_re[sy * N + sx] = w;
            sum += w;
        }
    }

    const inv_sum = 1.0 / sum;
    for (0..N_PIXELS) |i| {
        psf_re[i] *= inv_sum;
    }

    fft.fft2d(psf_re, psf_im, col_re, col_im, false);
}

pub const DeconvMetrics = struct {
    blurred_mse: f32,
    restored_mse: f32,
    total_flux: f32,
    checksum: u64,
};

pub fn runDampedRichardsonLucy(allocator: std.mem.Allocator, iterations: usize) !DeconvMetrics {
    const truth = try allocator.alloc(f32, N_PIXELS);
    const observed = try allocator.alloc(f32, N_PIXELS);
    const psf_re = try allocator.alloc(f32, N_PIXELS);
    const psf_im = try allocator.alloc(f32, N_PIXELS);

    const est = try allocator.alloc(f32, N_PIXELS);
    const prev_est = try allocator.alloc(f32, N_PIXELS);
    const extrap = try allocator.alloc(f32, N_PIXELS);
    const dir_prev = try allocator.alloc(f32, N_PIXELS);

    const work_re = try allocator.alloc(f32, N_PIXELS);
    const work_im = try allocator.alloc(f32, N_PIXELS);
    const conv_re = try allocator.alloc(f32, N_PIXELS);
    const conv_im = try allocator.alloc(f32, N_PIXELS);

    const col_re = try allocator.alloc(f32, N);
    const col_im = try allocator.alloc(f32, N);

    synthesizeTruth(truth);
    buildPsfSpectrum(psf_re, psf_im, col_re, col_im);

    // Forward blur: observed = IFFT(FFT(truth) * H) + deterministic sensor noise
    @memcpy(work_re, truth);
    @memset(work_im, 0.0);
    fft.fft2d(work_re, work_im, col_re, col_im, false);
    fft.complexMulPlanes(work_re, work_im, psf_re, psf_im, conv_re, conv_im, false);
    fft.fft2d(conv_re, conv_im, col_re, col_im, true);

    var rng: u64 = 0x2026_1218_DECAF001;
    var blurred_sq_err: f64 = 0.0;
    for (0..N_PIXELS) |i| {
        rng = rng *% 6364136223846793005 +% 1442695040888963407;
        const u = (@as(f32, @floatFromInt((rng >> 40) & 0xFFFF)) / 65536.0) - 0.5;
        const noisy = @max(0.005, conv_re[i] + u * 0.006);
        observed[i] = noisy;
        est[i] = noisy;
        prev_est[i] = noisy;
        dir_prev[i] = 0.0;
        const diff = noisy - truth[i];
        blurred_sq_err += @as(f64, diff * diff);
    }

    // Damped + Biggs-Andrews accelerated Richardson-Lucy iterations
    const damp_thresh: f32 = 0.012;
    const damp_inv_t2: f32 = 2.0 / (damp_thresh * damp_thresh);
    const damp_order: f32 = 10.0;
    const eps: f32 = 1e-5;

    var alpha_num: f64 = 0.0;
    var alpha_den: f64 = 1e-9;

    for (0..iterations) |iter| {
        // Compute Biggs-Andrews acceleration parameter alpha
        var alpha: f32 = 0.0;
        if (iter >= 2) {
            const ratio = alpha_num / alpha_den;
            alpha = @floatCast(@max(0.0, @min(0.85, ratio)));
        }

        // Vector extrapolation y_k = max(eps, x_k + alpha * (x_k - x_{k-1}))
        const v_alpha: @Vector(4, f32) = @splat(alpha);
        const v_eps: @Vector(4, f32) = @splat(eps);
        var idx: usize = 0;
        while (idx + 4 <= N_PIXELS) : (idx += 4) {
            const vx: @Vector(4, f32) = est[idx..][0..4].*;
            const vp: @Vector(4, f32) = prev_est[idx..][0..4].*;
            const diff = vx - vp;
            const y = @max(v_eps, @mulAdd(@Vector(4, f32), v_alpha, diff, vx));
            extrap[idx..][0..4].* = y;
        }

        // Forward model c_k = conv(y_k, H)
        @memcpy(work_re, extrap);
        @memset(work_im, 0.0);
        fft.fft2d(work_re, work_im, col_re, col_im, false);
        fft.complexMulPlanes(work_re, work_im, psf_re, psf_im, conv_re, conv_im, false);
        fft.fft2d(conv_re, conv_im, col_re, col_im, true);

        // Lucy (1994) damped likelihood ratio plane
        for (0..N_PIXELS) |i| {
            const c = @max(eps, conv_re[i]);
            const g = @max(eps, observed[i]);
            const kl = g * @log(c / g) - c + g;
            const u = @min(1.0, @max(0.0, -damp_inv_t2 * kl));
            const u_pow = std.math.pow(f32, u, damp_order - 1.0);
            const damp_t = u_pow * (damp_order - (damp_order - 1.0) * u);
            const ratio_m1 = (g / c) - 1.0;
            work_re[i] = 1.0 + damp_t * ratio_m1;
            work_im[i] = 0.0;
        }

        // Backprojection: b_k = IFFT(FFT(damped_ratio) * H^*)
        fft.fft2d(work_re, work_im, col_re, col_im, false);
        fft.complexMulPlanes(work_re, work_im, psf_re, psf_im, conv_re, conv_im, true);
        fft.fft2d(conv_re, conv_im, col_re, col_im, true);

        // Multiplicative update & Biggs-Andrews dot products
        var num_acc: f64 = 0.0;
        var den_acc: f64 = 1e-9;
        for (0..N_PIXELS) |i| {
            const next_x = @max(eps, extrap[i] * @max(0.05, conv_re[i]));
            const g_dir = next_x - extrap[i];
            num_acc += @as(f64, g_dir * dir_prev[i]);
            den_acc += @as(f64, dir_prev[i] * dir_prev[i]);
            dir_prev[i] = g_dir;
            prev_est[i] = est[i];
            est[i] = next_x;
        }
        alpha_num = num_acc;
        alpha_den = den_acc;
    }

    var restored_sq_err: f64 = 0.0;
    var flux: f64 = 0.0;
    for (0..N_PIXELS) |i| {
        const d = est[i] - truth[i];
        restored_sq_err += @as(f64, d * d);
        flux += @as(f64, est[i]);
    }

    const bytes = std.mem.sliceAsBytes(est);
    const csum = std.hash.XxHash64.hash(0x524C_4445_434F_4E56, bytes);

    return .{
        .blurred_mse = @floatCast(blurred_sq_err / @as(f64, N_PIXELS)),
        .restored_mse = @floatCast(restored_sq_err / @as(f64, N_PIXELS)),
        .total_flux = @floatCast(flux),
        .checksum = csum,
    };
}
