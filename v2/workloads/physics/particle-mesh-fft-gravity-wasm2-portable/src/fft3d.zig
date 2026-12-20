const std = @import("std");
const math = std.math;

const Vec4d = @Vector(4, f64);

pub const Fft1DPlan = struct {
    n: usize,
    log2_n: u6,
    bitrev: []usize,
    // Precomputed twiddle tables for forward (-2*pi*k/m) and inverse (+2*pi*k/m)
    fwd_cos: []f64,
    fwd_sin: []f64,
    inv_cos: []f64,
    inv_sin: []f64,

    pub fn init(allocator: std.mem.Allocator, n: usize) !Fft1DPlan {
        std.debug.assert(n >= 4 and (n & (n - 1)) == 0);
        const log2_n: u6 = @intCast(@ctz(n));
        const bitrev = try allocator.alloc(usize, n);
        for (0..n) |i| {
            var rev: usize = 0;
            var x = i;
            var b: u6 = 0;
            while (b < log2_n) : (b += 1) {
                rev = (rev << 1) | (x & 1);
                x >>= 1;
            }
            bitrev[i] = rev;
        }

        // Total twiddle entries across stages: 1 + 2 + 4 + ... + n/2 = n - 1
        const fwd_cos = try allocator.alloc(f64, n);
        const fwd_sin = try allocator.alloc(f64, n);
        const inv_cos = try allocator.alloc(f64, n);
        const inv_sin = try allocator.alloc(f64, n);

        var offset: usize = 0;
        var half: usize = 1;
        while (half < n) : (half <<= 1) {
            const m = half << 1;
            const step = 2.0 * math.pi / @as(f64, @floatFromInt(m));
            for (0..half) |j| {
                const ang = step * @as(f64, @floatFromInt(j));
                const c = @cos(ang);
                const s = @sin(ang);
                fwd_cos[offset + j] = c;
                fwd_sin[offset + j] = -s;
                inv_cos[offset + j] = c;
                inv_sin[offset + j] = s;
            }
            offset += half;
        }

        return .{
            .n = n,
            .log2_n = log2_n,
            .bitrev = bitrev,
            .fwd_cos = fwd_cos,
            .fwd_sin = fwd_sin,
            .inv_cos = inv_cos,
            .inv_sin = inv_sin,
        };
    }

    /// Standard contiguous 1D complex Cooley-Tukey radix-2 FFT
    pub fn transformContiguous(self: *const Fft1DPlan, re: []f64, im: []f64, inverse: bool) void {
        const n = self.n;
        for (0..n) |i| {
            const j = self.bitrev[i];
            if (i < j) {
                const tr = re[i];
                re[i] = re[j];
                re[j] = tr;
                const ti = im[i];
                im[i] = im[j];
                im[j] = ti;
            }
        }

        const tw_c = if (inverse) self.inv_cos else self.fwd_cos;
        const tw_s = if (inverse) self.inv_sin else self.fwd_sin;

        var offset: usize = 0;
        var half: usize = 1;
        while (half < n) : (half <<= 1) {
            const m = half << 1;
            var k: usize = 0;
            while (k < n) : (k += m) {
                var j: usize = 0;
                while (j < half) : (j += 1) {
                    const wr = tw_c[offset + j];
                    const wi = tw_s[offset + j];
                    const idx0 = k + j;
                    const idx1 = idx0 + half;
                    const vr = re[idx1];
                    const vi = im[idx1];
                    const tr = wr * vr - wi * vi;
                    const ti = wr * vi + wi * vr;
                    const ur = re[idx0];
                    const ui = im[idx0];
                    re[idx0] = ur + tr;
                    im[idx0] = ui + ti;
                    re[idx1] = ur - tr;
                    im[idx1] = ui - ti;
                }
            }
            offset += half;
        }

        if (inverse) {
            const inv_n = 1.0 / @as(f64, @floatFromInt(n));
            for (0..n) |i| {
                re[i] *= inv_n;
                im[i] *= inv_n;
            }
        }
    }

    /// Vectorized 4-pencil parallel strided 1D FFT using @Vector(4, f64).
    /// Transforms 4 adjacent pencils at base + 0..3 with element stride `stride`.
    pub fn transformStrided4(
        self: *const Fft1DPlan,
        re: []f64,
        im: []f64,
        base: usize,
        stride: usize,
        inverse: bool,
    ) void {
        const n = self.n;
        for (0..n) |i| {
            const j = self.bitrev[i];
            if (i < j) {
                const off_i = base + i * stride;
                const off_j = base + j * stride;
                const tr: Vec4d = re[off_i..][0..4].*;
                re[off_i..][0..4].* = re[off_j..][0..4].*;
                re[off_j..][0..4].* = tr;
                const ti: Vec4d = im[off_i..][0..4].*;
                im[off_i..][0..4].* = im[off_j..][0..4].*;
                im[off_j..][0..4].* = ti;
            }
        }

        const tw_c = if (inverse) self.inv_cos else self.fwd_cos;
        const tw_s = if (inverse) self.inv_sin else self.fwd_sin;

        var offset: usize = 0;
        var half: usize = 1;
        while (half < n) : (half <<= 1) {
            const m = half << 1;
            var k: usize = 0;
            while (k < n) : (k += m) {
                var j: usize = 0;
                while (j < half) : (j += 1) {
                    const wr: Vec4d = @splat(tw_c[offset + j]);
                    const wi: Vec4d = @splat(tw_s[offset + j]);
                    const off0 = base + (k + j) * stride;
                    const off1 = base + (k + j + half) * stride;
                    const vr: Vec4d = re[off1..][0..4].*;
                    const vi: Vec4d = im[off1..][0..4].*;
                    const tr = wr * vr - wi * vi;
                    const ti = wr * vi + wi * vr;
                    const ur: Vec4d = re[off0..][0..4].*;
                    const ui: Vec4d = im[off0..][0..4].*;
                    re[off0..][0..4].* = ur + tr;
                    im[off0..][0..4].* = ui + ti;
                    re[off1..][0..4].* = ur - tr;
                    im[off1..][0..4].* = ui - ti;
                }
            }
            offset += half;
        }

        if (inverse) {
            const inv_n: Vec4d = @splat(1.0 / @as(f64, @floatFromInt(n)));
            for (0..n) |i| {
                const off = base + i * stride;
                const r: Vec4d = re[off..][0..4].*;
                const q: Vec4d = im[off..][0..4].*;
                re[off..][0..4].* = r * inv_n;
                im[off..][0..4].* = q * inv_n;
            }
        }
    }
};

pub const Fft3D = struct {
    nx: usize,
    ny: usize,
    nz: usize,
    plan_x: Fft1DPlan,
    plan_y: Fft1DPlan,
    plan_z: Fft1DPlan,

    pub fn init(allocator: std.mem.Allocator, nx: usize, ny: usize, nz: usize) !Fft3D {
        return .{
            .nx = nx,
            .ny = ny,
            .nz = nz,
            .plan_x = try Fft1DPlan.init(allocator, nx),
            .plan_y = try Fft1DPlan.init(allocator, ny),
            .plan_z = try Fft1DPlan.init(allocator, nz),
        };
    }

    /// 3D complex FFT in-place on [iz * ny * nx + iy * nx + ix] layout.
    /// Uses 4-pencil SIMD strided FFTs along Y and Z axes and contiguous FFTs along X.
    pub fn transform(self: *const Fft3D, re: []f64, im: []f64, inverse: bool) void {
        const nx = self.nx;
        const ny = self.ny;
        const nz = self.nz;
        const plane = nx * ny;

        // 1. Along X axis (contiguous length nx)
        for (0..nz) |iz| {
            const z_off = iz * plane;
            for (0..ny) |iy| {
                const off = z_off + iy * nx;
                self.plan_x.transformContiguous(re[off .. off + nx], im[off .. off + nx], inverse);
            }
        }

        // 2. Along Y axis (4 adjacent X pencils at a time, stride = nx)
        for (0..nz) |iz| {
            const z_off = iz * plane;
            var ix: usize = 0;
            while (ix < nx) : (ix += 4) {
                self.plan_y.transformStrided4(re, im, z_off + ix, nx, inverse);
            }
        }

        // 3. Along Z axis (4 adjacent X pencils at a time, stride = nx * ny)
        for (0..ny) |iy| {
            const y_off = iy * nx;
            var ix: usize = 0;
            while (ix < nx) : (ix += 4) {
                self.plan_z.transformStrided4(re, im, y_off + ix, plane, inverse);
            }
        }
    }
};
