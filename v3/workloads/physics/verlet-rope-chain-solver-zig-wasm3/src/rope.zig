const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f64) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn len(a: Vec3) f64 {
        return @sqrt(dot(a, a));
    }
};

pub const SphereObstacle = struct {
    center: Vec3,
    radius: f64,
};

pub const RopeChain = struct {
    prev_pos: []Vec3,
    curr_pos: []Vec3,
    inv_mass: []f64,
    rest_len: []f64,
    closed: bool,
    floor_y: f64,
    has_floor: bool,

    pub fn init(
        allocator: std.mem.Allocator,
        n_nodes: usize,
        closed: bool,
        has_floor: bool,
        floor_y: f64,
    ) !RopeChain {
        const n_segs = if (closed) n_nodes else n_nodes - 1;
        return .{
            .prev_pos = try allocator.alloc(Vec3, n_nodes),
            .curr_pos = try allocator.alloc(Vec3, n_nodes),
            .inv_mass = try allocator.alloc(f64, n_nodes),
            .rest_len = try allocator.alloc(f64, n_segs),
            .closed = closed,
            .floor_y = floor_y,
            .has_floor = has_floor,
        };
    }

    pub fn computeRestLengths(self: *RopeChain) void {
        const n = self.curr_pos.len;
        const seg_count = self.rest_len.len;
        for (0..seg_count) |i| {
            const j = (i + 1) % n;
            self.rest_len[i] = Vec3.sub(self.curr_pos[j], self.curr_pos[i]).len();
        }
    }

    pub fn step(
        self: *RopeChain,
        dt: f64,
        gravity: Vec3,
        fluid_vel: Vec3,
        drag_coeff: f64,
        damping: f64,
        iterations: usize,
        obstacle: ?SphereObstacle,
    ) void {
        const n = self.curr_pos.len;
        const dt2 = dt * dt;
        const inv_dt = 1.0 / dt;

        // 1. Verlet integration with quadratic hydrodynamic / aerodynamic drag
        for (0..n) |i| {
            const w = self.inv_mass[i];
            if (w == 0.0) {
                self.prev_pos[i] = self.curr_pos[i];
                continue;
            }
            const curr = self.curr_pos[i];
            const prev = self.prev_pos[i];
            const vel = Vec3.sub(curr, prev).scale(inv_dt);
            const rel_vel = Vec3.sub(fluid_vel, vel);
            const rel_spd = rel_vel.len();
            const drag_acc = rel_vel.scale(drag_coeff * rel_spd * w);
            const total_acc = Vec3.add(gravity, drag_acc);

            const disp = Vec3.sub(curr, prev).scale(damping);
            const next = Vec3.add(Vec3.add(curr, disp), total_acc.scale(dt2));
            self.prev_pos[i] = curr;
            self.curr_pos[i] = next;
        }

        // 2. Multi-iteration Gauss-Seidel inextensible distance projection
        const seg_count = self.rest_len.len;
        for (0..iterations) |iter| {
            const reverse = (iter & 1) == 1;
            for (0..seg_count) |k| {
                const idx = if (reverse) (seg_count - 1 - k) else k;
                const j = (idx + 1) % n;
                const wi = self.inv_mass[idx];
                const wj = self.inv_mass[j];
                const w_sum = wi + wj;
                if (w_sum <= 0.0) continue;

                const delta = Vec3.sub(self.curr_pos[j], self.curr_pos[idx]);
                const d = delta.len();
                if (d < 1e-12) continue;

                const err = (d - self.rest_len[idx]) / (d * w_sum);
                if (wi > 0.0) {
                    self.curr_pos[idx] = Vec3.add(self.curr_pos[idx], delta.scale(wi * err));
                }
                if (wj > 0.0) {
                    self.curr_pos[j] = Vec3.sub(self.curr_pos[j], delta.scale(wj * err));
                }
            }

            // 3. Floor & spherical obstacle contact projection inside solver loop
            if (self.has_floor) {
                for (0..n) |i| {
                    if (self.inv_mass[i] == 0.0) continue;
                    if (self.curr_pos[i].y < self.floor_y) {
                        self.curr_pos[i].y = self.floor_y;
                        // Friction damping on seabed contact
                        self.prev_pos[i].x = self.curr_pos[i].x - (self.curr_pos[i].x - self.prev_pos[i].x) * 0.85;
                        self.prev_pos[i].z = self.curr_pos[i].z - (self.curr_pos[i].z - self.prev_pos[i].z) * 0.85;
                    }
                }
            }
            if (obstacle) |obs| {
                for (0..n) |i| {
                    if (self.inv_mass[i] == 0.0) continue;
                    const diff = Vec3.sub(self.curr_pos[i], obs.center);
                    const dist = diff.len();
                    if (dist < obs.radius and dist > 1e-12) {
                        self.curr_pos[i] = Vec3.add(obs.center, diff.scale(obs.radius / dist));
                    }
                }
            }
        }
    }

    pub fn maxRelativeStretch(self: *const RopeChain) f64 {
        const n = self.curr_pos.len;
        var max_err: f64 = 0.0;
        for (0..self.rest_len.len) |i| {
            const j = (i + 1) % n;
            const d = Vec3.sub(self.curr_pos[j], self.curr_pos[i]).len();
            const rel = @abs(d - self.rest_len[i]) / self.rest_len[i];
            if (rel > max_err) max_err = rel;
        }
        return max_err;
    }

    pub fn totalPotentialEnergy(self: *const RopeChain, g: f64) f64 {
        var e: f64 = 0.0;
        for (0..self.curr_pos.len) |i| {
            if (self.inv_mass[i] <= 0.0) continue;
            const mass = 1.0 / self.inv_mass[i];
            e += mass * g * self.curr_pos[i].y;
        }
        return e;
    }
};
