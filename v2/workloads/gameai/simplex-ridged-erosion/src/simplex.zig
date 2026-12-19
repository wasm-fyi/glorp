const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const I32x4 = @Vector(4, i32);

const F2: f32 = 0.3660254037844386; // 0.5 * (sqrt(3) - 1)
const G2: f32 = 0.21132486540518713; // (3 - sqrt(3)) / 6

const GRAD_X = [12]f32{ 1, -1, 1, -1, 1, -1, 0, 0, 1, -1, 0, 0 };
const GRAD_Y = [12]f32{ 1, 1, -1, -1, 0, 0, 1, -1, 0, 0, 1, -1 };

pub const PermTable = struct {
    perm: [512]u8,

    pub fn init(seed: u64) PermTable {
        var pt: PermTable = undefined;
        var base: [256]u8 = undefined;
        for (0..256) |i| {
            base[i] = @intCast(i);
        }
        var s = seed;
        var i: usize = 255;
        while (i > 0) : (i -= 1) {
            s +%= 0x9e3779b97f4a7c15;
            var z = s;
            z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
            z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
            z = z ^ (z >> 31);
            const j: usize = @intCast(z % (i + 1));
            const tmp = base[i];
            base[i] = base[j];
            base[j] = tmp;
        }
        for (0..512) |k| {
            pt.perm[k] = base[k & 255];
        }
        return pt;
    }

    inline fn gradDot(self: *const PermTable, hash_idx: u8, dx: f32, dy: f32) f32 {
        const g = self.perm[hash_idx] % 12;
        return GRAD_X[g] * dx + GRAD_Y[g] * dy;
    }

    pub fn noise2D(self: *const PermTable, xin: f32, yin: f32) f32 {
        const s = (xin + yin) * F2;
        const i_f = @floor(xin + s);
        const j_f = @floor(yin + s);
        const i: i32 = @intFromFloat(i_f);
        const j: i32 = @intFromFloat(j_f);

        const t = (i_f + j_f) * G2;
        const x0 = xin - (i_f - t);
        const y0 = yin - (j_f - t);

        const step_i: i32 = if (x0 > y0) 1 else 0;
        const step_j: i32 = if (x0 > y0) 0 else 1;

        const x1 = x0 - @as(f32, @floatFromInt(step_i)) + G2;
        const y1 = y0 - @as(f32, @floatFromInt(step_j)) + G2;
        const x2 = x0 - 1.0 + 2.0 * G2;
        const y2 = y0 - 1.0 + 2.0 * G2;

        const ii: usize = @intCast(i & 255);
        const jj: usize = @intCast(j & 255);

        const gi0 = self.perm[ii + self.perm[jj]];
        const gi1 = self.perm[ii + @as(usize, @intCast(step_i)) + self.perm[jj + @as(usize, @intCast(step_j))]];
        const gi2 = self.perm[ii + 1 + self.perm[jj + 1]];

        var n0: f32 = 0.0;
        const t0 = 0.5 - x0 * x0 - y0 * y0;
        if (t0 > 0.0) {
            const t0_2 = t0 * t0;
            n0 = t0_2 * t0_2 * self.gradDot(gi0, x0, y0);
        }

        var n1: f32 = 0.0;
        const t1 = 0.5 - x1 * x1 - y1 * y1;
        if (t1 > 0.0) {
            const t1_2 = t1 * t1;
            n1 = t1_2 * t1_2 * self.gradDot(gi1, x1, y1);
        }

        var n2: f32 = 0.0;
        const t2 = 0.5 - x2 * x2 - y2 * y2;
        if (t2 > 0.0) {
            const t2_2 = t2 * t2;
            n2 = t2_2 * t2_2 * self.gradDot(gi2, x2, y2);
        }

        return 70.0 * (n0 + n1 + n2);
    }

    pub fn noise2D_x4(self: *const PermTable, xv: F32x4, yv: F32x4) F32x4 {
        const vf2: F32x4 = @splat(F2);
        const vg2: F32x4 = @splat(G2);
        const sv = (xv + yv) * vf2;
        const ifv = @floor(xv + sv);
        const jfv = @floor(yv + sv);
        const tv = (ifv + jfv) * vg2;
        const x0v = xv - (ifv - tv);
        const y0v = yv - (jfv - tv);

        var out: [4]f32 = undefined;
        inline for (0..4) |lane| {
            const i: i32 = @intFromFloat(ifv[lane]);
            const j: i32 = @intFromFloat(jfv[lane]);
            const x0 = x0v[lane];
            const y0 = y0v[lane];
            const step_i: i32 = if (x0 > y0) 1 else 0;
            const step_j: i32 = if (x0 > y0) 0 else 1;
            const x1 = x0 - @as(f32, @floatFromInt(step_i)) + G2;
            const y1 = y0 - @as(f32, @floatFromInt(step_j)) + G2;
            const x2 = x0 - 1.0 + 2.0 * G2;
            const y2 = y0 - 1.0 + 2.0 * G2;

            const ii: usize = @intCast(i & 255);
            const jj: usize = @intCast(j & 255);
            const gi0 = self.perm[ii + self.perm[jj]];
            const gi1 = self.perm[ii + @as(usize, @intCast(step_i)) + self.perm[jj + @as(usize, @intCast(step_j))]];
            const gi2 = self.perm[ii + 1 + self.perm[jj + 1]];

            var n0: f32 = 0.0;
            const t0 = 0.5 - x0 * x0 - y0 * y0;
            if (t0 > 0.0) {
                const t0_2 = t0 * t0;
                n0 = t0_2 * t0_2 * self.gradDot(gi0, x0, y0);
            }
            var n1: f32 = 0.0;
            const t1 = 0.5 - x1 * x1 - y1 * y1;
            if (t1 > 0.0) {
                const t1_2 = t1 * t1;
                n1 = t1_2 * t1_2 * self.gradDot(gi1, x1, y1);
            }
            var n2: f32 = 0.0;
            const t2 = 0.5 - x2 * x2 - y2 * y2;
            if (t2 > 0.0) {
                const t2_2 = t2 * t2;
                n2 = t2_2 * t2_2 * self.gradDot(gi2, x2, y2);
            }
            out[lane] = 70.0 * (n0 + n1 + n2);
        }
        return out;
    }

    /// Generates a Musgrave ridged multifractal alpine heightfield over `w x h`
    /// using SIMD128 4-wide evaluation and domain warping.
    pub fn generateRidgedTerrain(self: *const PermTable, heightmap: []f32, w: usize, h: usize) void {
        const inv_w: f32 = 1.0 / @as(f32, @floatFromInt(w));
        const inv_h: f32 = 1.0 / @as(f32, @floatFromInt(h));
        const x_offsets = F32x4{ 0.0, 1.0, 2.0, 3.0 };
        const v_one: F32x4 = @splat(1.0);
        const v_zero: F32x4 = @splat(0.0);
        const v_gain: F32x4 = @splat(2.0);
        const lacunarity: f32 = 2.08;
        const persistence: f32 = 0.52;

        for (0..h) |py| {
            const fy: f32 = @as(f32, @floatFromInt(py)) * inv_h * 3.2;
            const vy_base: F32x4 = @splat(fy);
            var px: usize = 0;
            while (px < w) : (px += 4) {
                const vx_base = (@as(F32x4, @splat(@floatFromInt(px))) + x_offsets) * @as(F32x4, @splat(inv_w * 3.2));

                // Mild domain warp for curved alpine valleys
                const wx = self.noise2D_x4(vx_base * @as(F32x4, @splat(0.65)) + @as(F32x4, @splat(3.1)), vy_base * @as(F32x4, @splat(0.65)) + @as(F32x4, @splat(1.7)));
                const wy = self.noise2D_x4(vx_base * @as(F32x4, @splat(0.65)) + @as(F32x4, @splat(8.4)), vy_base * @as(F32x4, @splat(0.65)) + @as(F32x4, @splat(5.2)));
                var sx = vx_base + wx * @as(F32x4, @splat(0.28));
                var sy = vy_base + wy * @as(F32x4, @splat(0.28));

                var sum: F32x4 = v_zero;
                var weight: F32x4 = v_one;
                var amp: f32 = 0.58;

                inline for (0..6) |_| {
                    const n = self.noise2D_x4(sx, sy);
                    var signal = v_one - @abs(n);
                    signal = signal * signal * weight;
                    weight = @min(@max(signal * v_gain, v_zero), v_one);
                    sum += signal * @as(F32x4, @splat(amp));
                    sx *= @as(F32x4, @splat(lacunarity));
                    sy *= @as(F32x4, @splat(lacunarity));
                    amp *= persistence;
                }

                // Radial mountain mass envelope so rivers drain toward lower edges
                const cx = (vx_base - @as(F32x4, @splat(1.6))) * @as(F32x4, @splat(0.55));
                const cy = (vy_base - @as(F32x4, @splat(1.6))) * @as(F32x4, @splat(0.55));
                const r2 = cx * cx + cy * cy;
                const falloff = @max(@as(F32x4, @splat(0.18)), v_one - r2 * @as(F32x4, @splat(0.52)));
                const final_h = sum * falloff * @as(F32x4, @splat(85.0));

                const row_idx = py * w + px;
                inline for (0..4) |lane| {
                    heightmap[row_idx + lane] = final_h[lane];
                }
            }
        }
    }
};
