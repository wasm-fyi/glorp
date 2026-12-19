const std = @import("std");
const math = std.math;

pub const ORDER: usize = 3;
pub const NUM_CH: usize = (ORDER + 1) * (ORDER + 1); // 16 ACN/SN3D channels
pub const NUM_SPEAKERS: usize = 12; // Regular icosahedron virtual speaker rig

/// SN3D max-rE weights for 3rd-order Ambisonics (Daniel / Zotter & Frank).
pub const MAX_RE_WEIGHTS: [NUM_CH]f32 = .{
    1.0, // l=0
    0.8611363, 0.8611363, 0.8611363, // l=1
    0.6123724, 0.6123724, 0.6123724, 0.6123724, 0.6123724, // l=2
    0.3046032, 0.3046032, 0.3046032, 0.3046032, 0.3046032, 0.3046032, 0.3046032, // l=3
};

/// SN3D to N3D normalization multipliers sqrt(2*l + 1) for mode-matching decoding.
pub const SN3D_TO_N3D: [NUM_CH]f32 = .{
    1.0,
    1.7320508, 1.7320508, 1.7320508,
    2.2360680, 2.2360680, 2.2360680, 2.2360680, 2.2360680,
    2.6457513, 2.6457513, 2.6457513, 2.6457513, 2.6457513, 2.6457513, 2.6457513,
};

/// Evaluate all 16 real 3rd-order spherical harmonics in ACN order with SN3D normalization.
/// Input (x, y, z) must be a unit direction vector (front=+x, left=+y, up=+z).
pub fn evalACN_SN3D(x: f32, y: f32, z: f32) [NUM_CH]f32 {
    const x2 = x * x;
    const y2 = y * y;
    const z2 = z * z;

    const sqrt3: f32 = 1.7320508075688772;
    const sqrt15: f32 = 3.872983346207417;
    const sqrt5_8: f32 = 0.7905694150420949; // sqrt(5/8)
    const sqrt3_8: f32 = 0.6123724356957945; // sqrt(3/8)
    const sqrt15_4: f32 = 1.9364916731037085; // sqrt(15/4)

    return .{
        // l = 0
        1.0,
        // l = 1 (ACN 1: m=-1 -> y, ACN 2: m=0 -> z, ACN 3: m=+1 -> x)
        y,
        z,
        x,
        // l = 2
        sqrt3 * x * y, // ACN 4 (m=-2)
        sqrt3 * y * z, // ACN 5 (m=-1)
        0.5 * (3.0 * z2 - 1.0), // ACN 6 (m=0)
        sqrt3 * x * z, // ACN 7 (m=+1)
        0.5 * sqrt3 * (x2 - y2), // ACN 8 (m=+2)
        // l = 3
        sqrt5_8 * y * (3.0 * x2 - y2), // ACN 9  (m=-3)
        sqrt15 * x * y * z, // ACN 10 (m=-2)
        sqrt3_8 * y * (5.0 * z2 - 1.0), // ACN 11 (m=-1)
        0.5 * z * (5.0 * z2 - 3.0), // ACN 12 (m=0)
        sqrt3_8 * x * (5.0 * z2 - 1.0), // ACN 13 (m=+1)
        sqrt15_4 * z * (x2 - y2), // ACN 14 (m=+2)
        sqrt5_8 * x * (x2 - 3.0 * y2), // ACN 15 (m=+3)
    };
}

/// Evaluate ACN/SN3D from azimuth (radians, CCW from +x) and elevation (radians from xy-plane).
pub fn evalFromAngles(azim: f32, elev: f32) [NUM_CH]f32 {
    const ce = @cos(elev);
    return evalACN_SN3D(ce * @cos(azim), ce * @sin(azim), @sin(elev));
}

/// Block-diagonal 3rd-order Ambisonics rotation matrix (order 0..3) using Ivanic-Ruedenberg recurrence.
/// Stored in compact block form: 1x1 + 3x3 + 5x5 + 7x7 = 84 floats.
pub const RotMatrix3 = struct {
    m1: [3][3]f32, // order 1 (indices -1, 0, +1 -> 0, 1, 2)
    m2: [5][5]f32, // order 2 (indices -2..+2 -> 0..4)
    m3: [7][7]f32, // order 3 (indices -3..+3 -> 0..6)

    fn getR(self: *const RotMatrix3, l: usize, m: i32, n: i32) f32 {
        const li: i32 = @intCast(l);
        if (m < -li or m > li or n < -li or n > li) return 0.0;
        const mi: usize = @intCast(m + li);
        const ni: usize = @intCast(n + li);
        return switch (l) {
            1 => self.m1[mi][ni],
            2 => self.m2[mi][ni],
            3 => self.m3[mi][ni],
            else => 1.0,
        };
    }

    fn funcP(self: *const RotMatrix3, i: i32, l: usize, a: i32, b: i32) f32 {
        const lm1 = l - 1;
        const li: i32 = @intCast(l);
        if (b == li) {
            return self.getR(1, i, 1) * self.getR(lm1, a, li - 1) -
                self.getR(1, i, -1) * self.getR(lm1, a, -(li - 1));
        } else if (b == -li) {
            return self.getR(1, i, 1) * self.getR(lm1, a, -(li - 1)) +
                self.getR(1, i, -1) * self.getR(lm1, a, li - 1);
        } else {
            return self.getR(1, i, 0) * self.getR(lm1, a, b);
        }
    }

    fn funcU(self: *const RotMatrix3, l: usize, m: i32, n: i32) f32 {
        return self.funcP(0, l, m, n);
    }

    fn funcV(self: *const RotMatrix3, l: usize, m: i32, n: i32) f32 {
        if (m == 0) {
            return self.funcP(1, l, 1, n) + self.funcP(-1, l, -1, n);
        } else if (m > 0) {
            const d: f32 = if (m == 1) 1.0 else 0.0;
            return self.funcP(1, l, m - 1, n) * @sqrt(1.0 + d) -
                self.funcP(-1, l, -(m - 1), n) * (1.0 - d);
        } else {
            const d: f32 = if (m == -1) 1.0 else 0.0;
            return self.funcP(1, l, m + 1, n) * (1.0 - d) +
                self.funcP(-1, l, -(m + 1), n) * @sqrt(1.0 + d);
        }
    }

    fn funcW(self: *const RotMatrix3, l: usize, m: i32, n: i32) f32 {
        if (m == 0) return 0.0;
        if (m > 0) {
            return self.funcP(1, l, m + 1, n) + self.funcP(-1, l, -(m + 1), n);
        } else {
            return self.funcP(1, l, m - 1, n) - self.funcP(-1, l, -(m - 1), n);
        }
    }

    fn computeElem(self: *const RotMatrix3, l: usize, m: i32, n: i32) f32 {
        const lf: f32 = @floatFromInt(l);
        const mf: f32 = @floatFromInt(m);
        const nf: f32 = @floatFromInt(n);
        const am: f32 = @abs(mf);
        const an: f32 = @abs(nf);
        const d: f32 = if (m == 0) 1.0 else 0.0;

        const denom: f32 = if (an == lf)
            2.0 * lf * (2.0 * lf - 1.0)
        else
            (lf + nf) * (lf - nf);

        const u_num = (lf + mf) * (lf - mf);
        const u = if (u_num > 0.0) @sqrt(u_num / denom) else 0.0;

        const v_num = (1.0 + d) * (lf + am - 1.0) * (lf + am);
        const v = if (v_num > 0.0) 0.5 * @sqrt(v_num / denom) * (1.0 - 2.0 * d) else 0.0;

        const w_num = (lf - am - 1.0) * (lf - am);
        const w = if (w_num > 0.0) -0.5 * @sqrt(w_num / denom) * (1.0 - d) else 0.0;

        var res: f32 = 0.0;
        if (u != 0.0) res += u * self.funcU(l, m, n);
        if (v != 0.0) res += v * self.funcV(l, m, n);
        if (w != 0.0) res += w * self.funcW(l, m, n);
        return res;
    }

    /// Construct 3rd-order Ambisonics rotation matrix from listener yaw (z), pitch (y), roll (x).
    pub fn fromYawPitchRoll(yaw: f32, pitch: f32, roll: f32) RotMatrix3 {
        const cy = @cos(yaw);
        const sy = @sin(yaw);
        const cp = @cos(pitch);
        const sp = @sin(pitch);
        const cr = @cos(roll);
        const sr = @sin(roll);

        // Standard 3D rotation matrix R = Rz(yaw) * Ry(pitch) * Rx(roll) acting on (x, y, z)
        const rxx = cy * cp;
        const rxy = cy * sp * sr - sy * cr;
        const rxz = cy * sp * cr + sy * sr;
        const ryx = sy * cp;
        const ryy = sy * sp * sr + cy * cr;
        const ryz = sy * sp * cr - cy * sr;
        const rzx = -sp;
        const rzy = cp * sr;
        const rzz = cp * cr;

        var out: RotMatrix3 = .{
            // Order 1 in ACN basis (y, z, x) -> indices (-1, 0, +1)
            .m1 = .{
                .{ ryy, ryz, ryx },
                .{ rzy, rzz, rzx },
                .{ rxy, rxz, rxx },
            },
            .m2 = undefined,
            .m3 = undefined,
        };

        // Order 2 via Ivanic-Ruedenberg recurrence
        for (0..5) |mi| {
            const m: i32 = @as(i32, @intCast(mi)) - 2;
            for (0..5) |ni| {
                const n: i32 = @as(i32, @intCast(ni)) - 2;
                out.m2[mi][ni] = out.computeElem(2, m, n);
            }
        }

        // Order 3 via Ivanic-Ruedenberg recurrence
        for (0..7) |mi| {
            const m: i32 = @as(i32, @intCast(mi)) - 3;
            for (0..7) |ni| {
                const n: i32 = @as(i32, @intCast(ni)) - 3;
                out.m3[mi][ni] = out.computeElem(3, m, n);
            }
        }

        return out;
    }

    /// Rotate a 16-channel ACN/SN3D Ambisonic sample vector in-place.
    pub fn apply(self: *const RotMatrix3, in_ch: *const [NUM_CH]f32) [NUM_CH]f32 {
        var out: [NUM_CH]f32 = undefined;
        out[0] = in_ch[0];

        // Order 1 (ACN 1..3)
        inline for (0..3) |i| {
            out[1 + i] = self.m1[i][0] * in_ch[1] +
                self.m1[i][1] * in_ch[2] +
                self.m1[i][2] * in_ch[3];
        }

        // Order 2 (ACN 4..8)
        inline for (0..5) |i| {
            var s: f32 = 0.0;
            inline for (0..5) |j| {
                s += self.m2[i][j] * in_ch[4 + j];
            }
            out[4 + i] = s;
        }

        // Order 3 (ACN 9..15)
        inline for (0..7) |i| {
            var s: f32 = 0.0;
            inline for (0..7) |j| {
                s += self.m3[i][j] * in_ch[9 + j];
            }
            out[9 + i] = s;
        }

        return out;
    }
};

/// Virtual 12-speaker icosahedral decoder + stereo binaural head-shadow ITD/ILD downmixer.
pub const DualBandDecoder = struct {
    /// Basic sampling decoder matrix [NUM_SPEAKERS][NUM_CH] for low frequencies (<700 Hz)
    basic_mat: [NUM_SPEAKERS][NUM_CH]f32,
    /// Max-rE weighted decoder matrix [NUM_SPEAKERS][NUM_CH] for high frequencies (>700 Hz)
    maxre_mat: [NUM_SPEAKERS][NUM_CH]f32,
    /// Binaural left/right gain weights for each virtual speaker (with ILD head shadow)
    bin_l: [NUM_SPEAKERS]f32,
    bin_r: [NUM_SPEAKERS]f32,
    /// Integer ITD delay in samples per virtual speaker for L and R ears
    itd_l: [NUM_SPEAKERS]u8,
    itd_r: [NUM_SPEAKERS]u8,

    pub fn init() DualBandDecoder {
        const phi: f32 = 1.618033988749895;
        const norm: f32 = 1.0 / @sqrt(1.0 + phi * phi);
        const a: f32 = norm;
        const b: f32 = phi * norm;

        // 12 vertices of a regular icosahedron (t-design for spherical harmonics!)
        const dirs = [NUM_SPEAKERS][3]f32{
            .{ a, b, 0.0 },   .{ -a, b, 0.0 },  .{ a, -b, 0.0 },  .{ -a, -b, 0.0 },
            .{ 0.0, a, b },   .{ 0.0, -a, b },  .{ 0.0, a, -b },  .{ 0.0, -a, -b },
            .{ b, 0.0, a },   .{ -b, 0.0, a },  .{ b, 0.0, -a },  .{ -b, 0.0, -a },
        };

        var dec: DualBandDecoder = undefined;
        const inv_sp: f32 = 1.0 / @as(f32, NUM_SPEAKERS);

        for (0..NUM_SPEAKERS) |s| {
            const x = dirs[s][0];
            const y = dirs[s][1];
            const z = dirs[s][2];
            const sh = evalACN_SN3D(x, y, z);
            for (0..NUM_CH) |c| {
                const base = sh[c] * SN3D_TO_N3D[c] * inv_sp;
                dec.basic_mat[s][c] = base;
                dec.maxre_mat[s][c] = base * MAX_RE_WEIGHTS[c];
            }

            // Woodworth spherical-head ITD & ILD approximation (left ear at +y, right ear at -y)
            const sin_lat = math.clamp(y, -1.0, 1.0);
            // Head shadow gain (ILD): near ear boosted, far ear attenuated
            dec.bin_l[s] = (0.55 + 0.35 * sin_lat + 0.08 * x) * (1.0 - 0.05 * @abs(z));
            dec.bin_r[s] = (0.55 - 0.35 * sin_lat + 0.08 * x) * (1.0 - 0.05 * @abs(z));

            // ITD up to ~16 samples (0.33 ms per ear differential at 48 kHz)
            const itd_f = 8.0 * sin_lat;
            if (itd_f >= 0.0) {
                dec.itd_l[s] = 0;
                dec.itd_r[s] = @intFromFloat(@min(15.0, @round(itd_f * 2.0)));
            } else {
                dec.itd_l[s] = @intFromFloat(@min(15.0, @round(-itd_f * 2.0)));
                dec.itd_r[s] = 0;
            }
        }

        return dec;
    }

    /// Decode low-band and high-band 16-channel Ambisonic vectors to 12 virtual speakers using SIMD.
    pub fn decodeDualBand(
        self: *const DualBandDecoder,
        lo: *const [NUM_CH]f32,
        hi: *const [NUM_CH]f32,
    ) [NUM_SPEAKERS]f32 {
        const Vec4 = @Vector(4, f32);
        var spk: [NUM_SPEAKERS]f32 = undefined;

        const lo0: Vec4 = lo[0..4].*;
        const lo1: Vec4 = lo[4..8].*;
        const lo2: Vec4 = lo[8..12].*;
        const lo3: Vec4 = lo[12..16].*;

        const hi0: Vec4 = hi[0..4].*;
        const hi1: Vec4 = hi[4..8].*;
        const hi2: Vec4 = hi[8..12].*;
        const hi3: Vec4 = hi[12..16].*;

        for (0..NUM_SPEAKERS) |s| {
            const b0: Vec4 = self.basic_mat[s][0..4].*;
            const b1: Vec4 = self.basic_mat[s][4..8].*;
            const b2: Vec4 = self.basic_mat[s][8..12].*;
            const b3: Vec4 = self.basic_mat[s][12..16].*;

            const m0: Vec4 = self.maxre_mat[s][0..4].*;
            const m1: Vec4 = self.maxre_mat[s][4..8].*;
            const m2: Vec4 = self.maxre_mat[s][8..12].*;
            const m3: Vec4 = self.maxre_mat[s][12..16].*;

            const sum_v = (b0 * lo0 + b1 * lo1) + (b2 * lo2 + b3 * lo3) +
                (m0 * hi0 + m1 * hi1) + (m2 * hi2 + m3 * hi3);
            spk[s] = @reduce(.Add, sum_v);
        }
        return spk;
    }
};
