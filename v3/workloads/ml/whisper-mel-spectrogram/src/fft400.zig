const std = @import("std");

pub const N_FFT: usize = 400;
pub const N_FREQ: usize = N_FFT / 2 + 1; // 201

pub const Complex = struct {
    re: f32,
    im: f32,
};

pub const Fft400Plan = struct {
    // Twiddle tables for Stockham mixed-radix 4 * 4 * 5 * 5 = 400
    // Pass 1: s=1, r=4, m=100 (twiddles all 1)
    // Pass 2: s=4, r=4, m=25  (j in 0..4, q in 0..4 -> W_16^(j*q))
    // Pass 3: s=16, r=5, m=5  (j in 0..16, q in 0..5 -> W_80^(j*q))
    // Pass 4: s=80, r=5, m=1  (j in 0..80, q in 0..5 -> W_400^(j*q))
    tw2: [4][4]Complex,
    tw3: [16][5]Complex,
    tw4: [80][5]Complex,
    // 5-point DFT constants: W_5^1, W_5^2
    c5_cos1: f32,
    c5_sin1: f32,
    c5_cos2: f32,
    c5_sin2: f32,

    pub fn init() Fft400Plan {
        var plan: Fft400Plan = undefined;
        const two_pi: f64 = 2.0 * std.math.pi;

        for (0..4) |j| {
            for (0..4) |q| {
                const angle = -two_pi * @as(f64, @floatFromInt(j * q)) / 16.0;
                plan.tw2[j][q] = .{
                    .re = @floatCast(@cos(angle)),
                    .im = @floatCast(@sin(angle)),
                };
            }
        }
        for (0..16) |j| {
            for (0..5) |q| {
                const angle = -two_pi * @as(f64, @floatFromInt(j * q)) / 80.0;
                plan.tw3[j][q] = .{
                    .re = @floatCast(@cos(angle)),
                    .im = @floatCast(@sin(angle)),
                };
            }
        }
        for (0..80) |j| {
            for (0..5) |q| {
                const angle = -two_pi * @as(f64, @floatFromInt(j * q)) / 400.0;
                plan.tw4[j][q] = .{
                    .re = @floatCast(@cos(angle)),
                    .im = @floatCast(@sin(angle)),
                };
            }
        }

        const a1 = -two_pi / 5.0;
        const a2 = -2.0 * two_pi / 5.0;
        plan.c5_cos1 = @floatCast(@cos(a1));
        plan.c5_sin1 = @floatCast(@sin(a1));
        plan.c5_cos2 = @floatCast(@cos(a2));
        plan.c5_sin2 = @floatCast(@sin(a2));
        return plan;
    }

    inline fn cmul(a: Complex, b: Complex) Complex {
        return .{
            .re = @mulAdd(f32, a.re, b.re, -a.im * b.im),
            .im = @mulAdd(f32, a.re, b.im, a.im * b.re),
        };
    }

    inline fn cadd(a: Complex, b: Complex) Complex {
        return .{ .re = a.re + b.re, .im = a.im + b.im };
    }

    inline fn csub(a: Complex, b: Complex) Complex {
        return .{ .re = a.re - b.re, .im = a.im - b.im };
    }

    inline fn dft4(x0: Complex, x1: Complex, x2: Complex, x3: Complex) [4]Complex {
        const t0 = cadd(x0, x2);
        const t1 = csub(x0, x2);
        const t2 = cadd(x1, x3);
        const t3 = csub(x1, x3);
        // -i * t3 = (t3.im, -t3.re)
        const neg_i_t3 = Complex{ .re = t3.im, .im = -t3.re };
        return .{
            cadd(t0, t2),
            cadd(t1, neg_i_t3),
            csub(t0, t2),
            csub(t1, neg_i_t3),
        };
    }

    inline fn dft5(self: *const Fft400Plan, x: [5]Complex) [5]Complex {
        const t1 = cadd(x[1], x[4]);
        const t2 = cadd(x[2], x[3]);
        const t3 = csub(x[1], x[4]);
        const t4 = csub(x[2], x[3]);

        const y0 = cadd(x[0], cadd(t1, t2));

        const r1 = Complex{
            .re = x[0].re + self.c5_cos1 * t1.re + self.c5_cos2 * t2.re,
            .im = x[0].im + self.c5_cos1 * t1.im + self.c5_cos2 * t2.im,
        };
        const r2 = Complex{
            .re = x[0].re + self.c5_cos2 * t1.re + self.c5_cos1 * t2.re,
            .im = x[0].im + self.c5_cos2 * t1.im + self.c5_cos1 * t2.im,
        };

        // i * (sin1 * t3 + sin2 * t4) => (-im, +re)
        const s1_re = -(self.c5_sin1 * t3.im + self.c5_sin2 * t4.im);
        const s1_im = self.c5_sin1 * t3.re + self.c5_sin2 * t4.re;
        const s2_re = -(self.c5_sin2 * t3.im - self.c5_sin1 * t4.im);
        const s2_im = self.c5_sin2 * t3.re - self.c5_sin1 * t4.re;

        return .{
            y0,
            .{ .re = r1.re + s1_re, .im = r1.im + s1_im },
            .{ .re = r2.re + s2_re, .im = r2.im + s2_im },
            .{ .re = r2.re - s2_re, .im = r2.im - s2_im },
            .{ .re = r1.re - s1_re, .im = r1.im - s1_im },
        };
    }

    /// Computes exact 400-point complex FFT via Stockham auto-sort mixed-radix (4 * 4 * 5 * 5)
    /// and outputs the 201 one-sided power spectrum bins |X[k]|^2.
    pub fn forwardPowerSpectrum(
        self: *const Fft400Plan,
        windowed: *const [N_FFT]f32,
        power_out: *[N_FREQ]f32,
    ) void {
        var buf_a: [N_FFT]Complex = undefined;
        var buf_b: [N_FFT]Complex = undefined;

        for (0..N_FFT) |i| {
            buf_a[i] = .{ .re = windowed[i], .im = 0.0 };
        }

        // Pass 1: s=1, r=4, m=100 (buf_a -> buf_b)
        for (0..100) |k0| {
            const y = dft4(
                buf_a[k0],
                buf_a[k0 + 100],
                buf_a[k0 + 200],
                buf_a[k0 + 300],
            );
            const base = 4 * k0;
            buf_b[base + 0] = y[0];
            buf_b[base + 1] = y[1];
            buf_b[base + 2] = y[2];
            buf_b[base + 3] = y[3];
        }

        // Pass 2: s=4, r=4, m=25 (buf_b -> buf_a)
        for (0..25) |k0| {
            for (0..4) |j| {
                const x0 = buf_b[j + 4 * (k0 + 0)];
                const x1 = cmul(buf_b[j + 4 * (k0 + 25)], self.tw2[j][1]);
                const x2 = cmul(buf_b[j + 4 * (k0 + 50)], self.tw2[j][2]);
                const x3 = cmul(buf_b[j + 4 * (k0 + 75)], self.tw2[j][3]);
                const y = dft4(x0, x1, x2, x3);
                for (0..4) |p| {
                    buf_a[j + 4 * (p + 4 * k0)] = y[p];
                }
            }
        }

        // Pass 3: s=16, r=5, m=5 (buf_a -> buf_b)
        for (0..5) |k0| {
            for (0..16) |j| {
                const x = [5]Complex{
                    buf_a[j + 16 * (k0 + 0)],
                    cmul(buf_a[j + 16 * (k0 + 5)], self.tw3[j][1]),
                    cmul(buf_a[j + 16 * (k0 + 10)], self.tw3[j][2]),
                    cmul(buf_a[j + 16 * (k0 + 15)], self.tw3[j][3]),
                    cmul(buf_a[j + 16 * (k0 + 20)], self.tw3[j][4]),
                };
                const y = self.dft5(x);
                for (0..5) |p| {
                    buf_b[j + 16 * (p + 5 * k0)] = y[p];
                }
            }
        }

        // Pass 4: s=80, r=5, m=1 (buf_b -> buf_a)
        for (0..80) |j| {
            const x = [5]Complex{
                buf_b[j + 0],
                cmul(buf_b[j + 80], self.tw4[j][1]),
                cmul(buf_b[j + 160], self.tw4[j][2]),
                cmul(buf_b[j + 240], self.tw4[j][3]),
                cmul(buf_b[j + 320], self.tw4[j][4]),
            };
            const y = self.dft5(x);
            for (0..5) |p| {
                buf_a[j + 80 * p] = y[p];
            }
        }

        // Compute power spectrum |X[k]|^2 for k = 0..200 using SIMD on chunks of 4
        const Vec4 = @Vector(4, f32);
        var k: usize = 0;
        while (k + 4 <= N_FREQ) : (k += 4) {
            const vr = Vec4{ buf_a[k].re, buf_a[k + 1].re, buf_a[k + 2].re, buf_a[k + 3].re };
            const vi = Vec4{ buf_a[k].im, buf_a[k + 1].im, buf_a[k + 2].im, buf_a[k + 3].im };
            const pwr = @mulAdd(Vec4, vr, vr, vi * vi);
            power_out[k..][0..4].* = pwr;
        }
        while (k < N_FREQ) : (k += 1) {
            const c = buf_a[k];
            power_out[k] = @mulAdd(f32, c.re, c.re, c.im * c.im);
        }
    }
};
