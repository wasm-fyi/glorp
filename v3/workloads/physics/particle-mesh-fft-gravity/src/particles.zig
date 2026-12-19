const std = @import("std");
const math = std.math;

pub const Vec4d = @Vector(4, f64);

pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn nextU64(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    pub fn nextF64(self: *SplitMix64) f64 {
        const u = self.nextU64() >> 11;
        return @as(f64, @floatFromInt(u)) * (1.0 / 9007199254740992.0);
    }

    pub fn nextGaussian(self: *SplitMix64) f64 {
        const r1 = @max(1.0e-12, self.nextF64());
        const r2 = self.nextF64();
        return @sqrt(-2.0 * @log(r1)) * @cos(2.0 * math.pi * r2);
    }
};

pub const ParticleSystem = struct {
    count: usize,
    box_size: f64,
    x: []f64,
    y: []f64,
    z: []f64,
    vx: []f64,
    vy: []f64,
    vz: []f64,
    ax: []f64,
    ay: []f64,
    az: []f64,
    mass: []f64,

    pub fn init(allocator: std.mem.Allocator, count: usize, box_size: f64) !ParticleSystem {
        return .{
            .count = count,
            .box_size = box_size,
            .x = try allocator.alloc(f64, count),
            .y = try allocator.alloc(f64, count),
            .z = try allocator.alloc(f64, count),
            .vx = try allocator.alloc(f64, count),
            .vy = try allocator.alloc(f64, count),
            .vz = try allocator.alloc(f64, count),
            .ax = try allocator.alloc(f64, count),
            .ay = try allocator.alloc(f64, count),
            .az = try allocator.alloc(f64, count),
            .mass = try allocator.alloc(f64, count),
        };
    }

    /// Initializes a rotating self-gravitating Kuzmin-exponential astrophysical disk
    /// with a central Hernquist bulge and an m=2 grand-design spiral/bar perturbation.
    pub fn initAstrophysicalDisk(self: *ParticleSystem, grav_g: f64, seed: u64) void {
        var rng = SplitMix64.init(seed);
        const half_l = 0.5 * self.box_size;
        const r_disk = 0.16 * self.box_size;
        const z_scale = 0.018 * self.box_size;
        const r_bulge = 0.045 * self.box_size;
        const bulge_count = self.count / 5;
        const total_mass: f64 = 120.0;
        const m_bulge = total_mass * 0.28;
        const m_disk = total_mass * 0.72;
        const m_p_bulge = m_bulge / @as(f64, @floatFromInt(bulge_count));
        const m_p_disk = m_disk / @as(f64, @floatFromInt(self.count - bulge_count));

        // 1. Central Hernquist spherical bulge
        var i: usize = 0;
        while (i < bulge_count) : (i += 1) {
            const u = @min(0.96, rng.nextF64());
            const su = @sqrt(u);
            const r = r_bulge * (su / (1.0 - su));
            const r_clamped = @min(r, 0.28 * self.box_size);
            const cos_th = 2.0 * rng.nextF64() - 1.0;
            const sin_th = @sqrt(@max(0.0, 1.0 - cos_th * cos_th));
            const phi = 2.0 * math.pi * rng.nextF64();

            const dx = r_clamped * sin_th * @cos(phi);
            const dy = r_clamped * sin_th * @sin(phi);
            const dz = r_clamped * cos_th;

            self.x[i] = wrapCoord(half_l + dx, self.box_size);
            self.y[i] = wrapCoord(half_l + dy, self.box_size);
            self.z[i] = wrapCoord(half_l + dz, self.box_size);

            // Isotropic Jeans velocity dispersion + mild bulge rotation
            const v_esc = @sqrt(2.0 * grav_g * m_bulge / (r_clamped + r_bulge));
            const sigma = 0.24 * v_esc;
            const v_rot = 0.15 * v_esc * sin_th;
            self.vx[i] = -v_rot * @sin(phi) + sigma * rng.nextGaussian();
            self.vy[i] = v_rot * @cos(phi) + sigma * rng.nextGaussian();
            self.vz[i] = sigma * rng.nextGaussian();
            self.ax[i] = 0.0;
            self.ay[i] = 0.0;
            self.az[i] = 0.0;
            self.mass[i] = m_p_bulge;
        }

        // 2. Rotating exponential disk with m=2 spiral arm density wave
        while (i < self.count) : (i += 1) {
            // Inverse-transform radial sampling approximating r * exp(-r / r_disk)
            const r1 = @max(1.0e-6, rng.nextF64());
            const r2 = @max(1.0e-6, rng.nextF64());
            var r = -r_disk * (@log(r1) + @log(r2)) * 0.55;
            r = @min(@max(r, 0.015 * self.box_size), 0.38 * self.box_size);

            // Azimuth with m=2 logarithmic spiral arm perturbation
            var phi = 2.0 * math.pi * rng.nextF64();
            const pitch_phase = 2.0 * phi - 3.6 * @log(r / r_disk + 0.25);
            phi += 0.14 * @sin(pitch_phase);

            // Vertical sech^2-like Gaussian flaring profile
            const h_z = z_scale * (1.0 + 0.35 * (r / r_disk));
            const dz = h_z * rng.nextGaussian();
            const dx = r * @cos(phi);
            const dy = r * @sin(phi);

            self.x[i] = wrapCoord(half_l + dx, self.box_size);
            self.y[i] = wrapCoord(half_l + dy, self.box_size);
            self.z[i] = wrapCoord(half_l + dz, self.box_size);

            // Enclosed mass estimate for circular rotation curve v_c(r)
            const m_enc_bulge = m_bulge * (r * r) / ((r + r_bulge) * (r + r_bulge));
            const x_r = r / r_disk;
            const m_enc_disk = m_disk * (1.0 - (1.0 + x_r) * @exp(-x_r));
            const m_enc = m_enc_bulge + m_enc_disk;
            const v_circ = @sqrt(grav_g * m_enc / @sqrt(r * r + 0.0004 * self.box_size * self.box_size));

            // Toomre-Q stabilizing radial/azimuthal/vertical velocity dispersion
            const sig_r = 0.11 * v_circ * @exp(-0.5 * x_r);
            const sig_z = 0.5 * sig_r;
            const vr = sig_r * rng.nextGaussian();
            const vt = v_circ + 0.7 * sig_r * rng.nextGaussian();

            self.vx[i] = vr * @cos(phi) - vt * @sin(phi);
            self.vy[i] = vr * @sin(phi) + vt * @cos(phi);
            self.vz[i] = sig_z * rng.nextGaussian();
            self.ax[i] = 0.0;
            self.ay[i] = 0.0;
            self.az[i] = 0.0;
            self.mass[i] = m_p_disk;
        }

        // Remove net center-of-mass momentum drift
        var px: f64 = 0.0;
        var py: f64 = 0.0;
        var pz: f64 = 0.0;
        var m_sum: f64 = 0.0;
        for (0..self.count) |k| {
            const m = self.mass[k];
            px += m * self.vx[k];
            py += m * self.vy[k];
            pz += m * self.vz[k];
            m_sum += m;
        }
        const inv_m = 1.0 / m_sum;
        const vcm_x = px * inv_m;
        const vcm_y = py * inv_m;
        const vcm_z = pz * inv_m;
        for (0..self.count) |k| {
            self.vx[k] -= vcm_x;
            self.vy[k] -= vcm_y;
            self.vz[k] -= vcm_z;
        }
    }

    /// Vectorized leapfrog Kick step: v += dt * a
    pub fn kick(self: *ParticleSystem, dt: f64) void {
        const dt_v: Vec4d = @splat(dt);
        var i: usize = 0;
        const n4 = self.count & ~@as(usize, 3);
        while (i < n4) : (i += 4) {
            var vx: Vec4d = self.vx[i..][0..4].*;
            var vy: Vec4d = self.vy[i..][0..4].*;
            var vz: Vec4d = self.vz[i..][0..4].*;
            const ax: Vec4d = self.ax[i..][0..4].*;
            const ay: Vec4d = self.ay[i..][0..4].*;
            const az: Vec4d = self.az[i..][0..4].*;
            vx = @mulAdd(Vec4d, ax, dt_v, vx);
            vy = @mulAdd(Vec4d, ay, dt_v, vy);
            vz = @mulAdd(Vec4d, az, dt_v, vz);
            self.vx[i..][0..4].* = vx;
            self.vy[i..][0..4].* = vy;
            self.vz[i..][0..4].* = vz;
        }
        while (i < self.count) : (i += 1) {
            self.vx[i] += dt * self.ax[i];
            self.vy[i] += dt * self.ay[i];
            self.vz[i] += dt * self.az[i];
        }
    }

    /// Vectorized leapfrog Drift step: x = wrap(x + dt * v, L)
    pub fn drift(self: *ParticleSystem, dt: f64) void {
        const L = self.box_size;
        const dt_v: Vec4d = @splat(dt);
        const l_v: Vec4d = @splat(L);
        const inv_l_v: Vec4d = @splat(1.0 / L);
        var i: usize = 0;
        const n4 = self.count & ~@as(usize, 3);
        while (i < n4) : (i += 4) {
            var px: Vec4d = self.x[i..][0..4].*;
            var py: Vec4d = self.y[i..][0..4].*;
            var pz: Vec4d = self.z[i..][0..4].*;
            const vx: Vec4d = self.vx[i..][0..4].*;
            const vy: Vec4d = self.vy[i..][0..4].*;
            const vz: Vec4d = self.vz[i..][0..4].*;
            px = @mulAdd(Vec4d, vx, dt_v, px);
            py = @mulAdd(Vec4d, vy, dt_v, py);
            pz = @mulAdd(Vec4d, vz, dt_v, pz);
            px -= @floor(px * inv_l_v) * l_v;
            py -= @floor(py * inv_l_v) * l_v;
            pz -= @floor(pz * inv_l_v) * l_v;
            self.x[i..][0..4].* = px;
            self.y[i..][0..4].* = py;
            self.z[i..][0..4].* = pz;
        }
        while (i < self.count) : (i += 1) {
            self.x[i] = wrapCoord(self.x[i] + dt * self.vx[i], L);
            self.y[i] = wrapCoord(self.y[i] + dt * self.vy[i], L);
            self.z[i] = wrapCoord(self.z[i] + dt * self.vz[i], L);
        }
    }
};

pub inline fn wrapCoord(val: f64, box_size: f64) f64 {
    var r = val - @floor(val / box_size) * box_size;
    if (r >= box_size) r -= box_size;
    if (r < 0.0) r += box_size;
    return r;
}
