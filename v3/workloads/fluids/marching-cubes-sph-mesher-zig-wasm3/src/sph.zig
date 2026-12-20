const std = @import("std");

pub const Vec4 = @Vector(4, f32);

pub const NUM_PARTICLES: usize = 384;
pub const HASH_SIZE: usize = 1024;
pub const H_RADIUS: f32 = 0.11;
pub const H2: f32 = H_RADIUS * H_RADIUS;
pub const PARTICLE_MASS: f32 = 0.0011;
pub const REST_DENSITY: f32 = 1.0;
pub const GAS_STIFFNESS: f32 = 2.6;
pub const VISCOSITY: f32 = 0.028;

// Poly6 & Spiky normalization constants in 3D
const PI: f32 = 3.14159265358979;
const POLY6_COEFF: f32 = 315.0 / (64.0 * PI * std.math.pow(f32, H_RADIUS, 9));
const SPIKY_GRAD_COEFF: f32 = -45.0 / (PI * std.math.pow(f32, H_RADIUS, 6));
const VISC_LAP_COEFF: f32 = 45.0 / (PI * std.math.pow(f32, H_RADIUS, 6));

pub const SphSystem = struct {
    pos: []Vec4, // (x, y, z, 0)
    vel: []Vec4,
    acc: []Vec4,
    density: []f32,
    pressure: []f32,
    cell_head: []i32,
    next_p: []i32,

    pub fn init(alloc: std.mem.Allocator) !SphSystem {
        var sys = SphSystem{
            .pos = try alloc.alloc(Vec4, NUM_PARTICLES),
            .vel = try alloc.alloc(Vec4, NUM_PARTICLES),
            .acc = try alloc.alloc(Vec4, NUM_PARTICLES),
            .density = try alloc.alloc(f32, NUM_PARTICLES),
            .pressure = try alloc.alloc(f32, NUM_PARTICLES),
            .cell_head = try alloc.alloc(i32, HASH_SIZE),
            .next_p = try alloc.alloc(i32, NUM_PARTICLES),
        };

        // Initialize two colliding liquid droplets/blobs inside [0.15, 0.85]^3
        var idx: usize = 0;
        const spacing: f32 = 0.042;
        var iz: usize = 0;
        while (iz < 6 and idx < NUM_PARTICLES) : (iz += 1) {
            var iy: usize = 0;
            while (iy < 8 and idx < NUM_PARTICLES) : (iy += 1) {
                var ix: usize = 0;
                while (ix < 8 and idx < NUM_PARTICLES) : (ix += 1) {
                    const fx = @as(f32, @floatFromInt(ix));
                    const fy = @as(f32, @floatFromInt(iy));
                    const fz = @as(f32, @floatFromInt(iz));
                    const jitter = @as(f32, @floatFromInt((idx * 37) % 11)) * 0.0007;

                    if (idx < NUM_PARTICLES / 2) {
                        sys.pos[idx] = .{
                            0.24 + fx * spacing + jitter,
                            0.35 + fy * spacing,
                            0.34 + fz * spacing,
                            0.0,
                        };
                        sys.vel[idx] = .{ 0.42, 0.05, 0.0, 0.0 };
                    } else {
                        sys.pos[idx] = .{
                            0.52 + (fx - 2.0) * spacing + jitter,
                            0.32 + fy * spacing,
                            0.36 + fz * spacing,
                            0.0,
                        };
                        sys.vel[idx] = .{ -0.38, 0.08, -0.02, 0.0 };
                    }
                    sys.acc[idx] = .{ 0.0, 0.0, 0.0, 0.0 };
                    sys.density[idx] = REST_DENSITY;
                    sys.pressure[idx] = 0.0;
                    idx += 1;
                }
            }
        }
        return sys;
    }

    pub fn hashCell(cx: i32, cy: i32, cz: i32) usize {
        const ux: u32 = @bitCast(cx *% 73856093);
        const uy: u32 = @bitCast(cy *% 19349663);
        const uz: u32 = @bitCast(cz *% 83492791);
        return @as(usize, (ux ^ uy ^ uz) & (HASH_SIZE - 1));
    }

    pub fn gridCoord(v: f32) i32 {
        return @intFromFloat(@floor(v / H_RADIUS));
    }

    pub fn buildHash(self: *SphSystem) void {
        @memset(self.cell_head, -1);
        for (0..NUM_PARTICLES) |i| {
            const p = self.pos[i];
            const h = hashCell(gridCoord(p[0]), gridCoord(p[1]), gridCoord(p[2]));
            self.next_p[i] = self.cell_head[h];
            self.cell_head[h] = @intCast(i);
        }
    }

    pub fn step(self: *SphSystem, dt: f32) void {
        self.buildHash();

        // 1. Density & Pressure via Poly6 kernel
        for (0..NUM_PARTICLES) |i| {
            const pi = self.pos[i];
            const gx = gridCoord(pi[0]);
            const gy = gridCoord(pi[1]);
            const gz = gridCoord(pi[2]);
            var rho: f32 = 0.0;

            var dz: i32 = -1;
            while (dz <= 1) : (dz += 1) {
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        const h = hashCell(gx + dx, gy + dy, gz + dz);
                        var j_idx = self.cell_head[h];
                        while (j_idx >= 0) {
                            const j: usize = @intCast(j_idx);
                            const diff = pi - self.pos[j];
                            const r2 = diff[0] * diff[0] + diff[1] * diff[1] + diff[2] * diff[2];
                            if (r2 < H2) {
                                const d = H2 - r2;
                                rho += PARTICLE_MASS * POLY6_COEFF * d * d * d;
                            }
                            j_idx = self.next_p[j];
                        }
                    }
                }
            }
            self.density[i] = @max(rho, 0.25 * REST_DENSITY);
            self.pressure[i] = @max(0.0, GAS_STIFFNESS * (self.density[i] - REST_DENSITY));
        }

        // 2. Pressure gradient (Spiky) + Viscosity Laplacian + Gravity
        for (0..NUM_PARTICLES) |i| {
            const pi = self.pos[i];
            const vi = self.vel[i];
            const gx = gridCoord(pi[0]);
            const gy = gridCoord(pi[1]);
            const gz = gridCoord(pi[2]);
            var f_press: Vec4 = .{ 0.0, 0.0, 0.0, 0.0 };
            var f_visc: Vec4 = .{ 0.0, 0.0, 0.0, 0.0 };

            var dz: i32 = -1;
            while (dz <= 1) : (dz += 1) {
                var dy: i32 = -1;
                while (dy <= 1) : (dy += 1) {
                    var dx: i32 = -1;
                    while (dx <= 1) : (dx += 1) {
                        const h = hashCell(gx + dx, gy + dy, gz + dz);
                        var j_idx = self.cell_head[h];
                        while (j_idx >= 0) {
                            const j: usize = @intCast(j_idx);
                            if (j != i) {
                                const diff = pi - self.pos[j];
                                const r2 = diff[0] * diff[0] + diff[1] * diff[1] + diff[2] * diff[2];
                                if (r2 > 1e-10 and r2 < H2) {
                                    const r = @sqrt(r2);
                                    const hr = H_RADIUS - r;
                                    const p_avg = (self.pressure[i] + self.pressure[j]) * 0.5;
                                    const scale_p = -PARTICLE_MASS * (p_avg / self.density[j]) * SPIKY_GRAD_COEFF * hr * hr / r;
                                    f_press += diff * @as(Vec4, @splat(scale_p));

                                    const scale_v = VISCOSITY * PARTICLE_MASS * VISC_LAP_COEFF * hr / self.density[j];
                                    f_visc += (self.vel[j] - vi) * @as(Vec4, @splat(scale_v));
                                }
                            }
                            j_idx = self.next_p[j];
                        }
                    }
                }
            }

            const grav: Vec4 = .{ 0.0, -1.8, 0.0, 0.0 };
            const inv_rho: Vec4 = @splat(1.0 / self.density[i]);
            self.acc[i] = (f_press + f_visc) * inv_rho + grav;
        }

        // 3. Symplectic Euler integration + bounding box collision
        const dt_v: Vec4 = @splat(dt);
        for (0..NUM_PARTICLES) |i| {
            var v = self.vel[i] + self.acc[i] * dt_v;
            var p = self.pos[i] + v * dt_v;
            const lo: f32 = 0.14;
            const hi: f32 = 0.86;
            const damp: f32 = -0.35;

            inline for (0..3) |axis| {
                if (p[axis] < lo) {
                    p[axis] = lo;
                    v[axis] *= damp;
                } else if (p[axis] > hi) {
                    p[axis] = hi;
                    v[axis] *= damp;
                }
            }
            p[3] = 0.0;
            v[3] = 0.0;
            self.pos[i] = p;
            self.vel[i] = v;
        }
    }
};
