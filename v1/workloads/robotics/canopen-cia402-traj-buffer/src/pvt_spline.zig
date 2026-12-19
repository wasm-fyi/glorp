const std = @import("std");

pub const PvtPoint = struct {
    pos_rad: f64,
    vel_rad_s: f64,
    dt_s: f64, // duration from previous waypoint to this waypoint
};

pub const InterpSample = struct {
    pos_rad: f64,
    vel_rad_s: f64,
    acc_rad_s2: f64,
};

pub const JointDynamics = struct {
    inertia_kgm2: f64,
    viscous_b: f64,
    coulomb_nm: f64,
    gravity_mgl: f64,
    rated_torque_nm: f64,
    counts_per_rev: f64,
};

pub fn evalCubicHermite(p0: f64, v0: f64, p1: f64, v1: f64, t_dur: f64, t_elapsed: f64) InterpSample {
    const T = if (t_dur > 1e-6) t_dur else 1e-6;
    const u_raw = t_elapsed / T;
    const u = if (u_raw < 0.0) 0.0 else if (u_raw > 1.0) 1.0 else u_raw;
    const uu2 = u * u;
    const uu3 = uu2 * u;

    // Hermite position basis
    const h00 = 2.0 * uu3 - 3.0 * uu2 + 1.0;
    const h10 = uu3 - 2.0 * uu2 + u;
    const h01 = -2.0 * uu3 + 3.0 * uu2;
    const h11 = uu3 - uu2;

    // First derivative wrt u
    const dh00 = 6.0 * uu2 - 6.0 * u;
    const dh10 = 3.0 * uu2 - 4.0 * u + 1.0;
    const dh01 = -6.0 * uu2 + 6.0 * u;
    const dh11 = 3.0 * uu2 - 2.0 * u;

    // Second derivative wrt u
    const d2h00 = 12.0 * u - 6.0;
    const d2h10 = 6.0 * u - 4.0;
    const d2h01 = -12.0 * u + 6.0;
    const d2h11 = 6.0 * u - 2.0;

    const inv_T = 1.0 / T;
    const inv_T2 = inv_T * inv_T;

    return InterpSample{
        .pos_rad = h00 * p0 + h10 * T * v0 + h01 * p1 + h11 * T * v1,
        .vel_rad_s = (dh00 * p0 + dh10 * T * v0 + dh01 * p1 + dh11 * T * v1) * inv_T,
        .acc_rad_s2 = (d2h00 * p0 + d2h10 * T * v0 + d2h01 * p1 + d2h11 * T * v1) * inv_T2,
    };
}

pub fn PvtRingBuffer(comptime CAP: usize) type {
    return struct {
        const Self = @This();
        items: [CAP]PvtPoint,
        head: usize,
        tail: usize,
        count: usize,
        cur_p0: f64,
        cur_v0: f64,
        seg_elapsed_s: f64,
        has_active: bool,

        pub fn init(init_pos: f64) Self {
            return Self{
                .items = @splat(.{ .pos_rad = 0.0, .vel_rad_s = 0.0, .dt_s = 0.02 }),
                .head = 0,
                .tail = 0,
                .count = 0,
                .cur_p0 = init_pos,
                .cur_v0 = 0.0,
                .seg_elapsed_s = 0.0,
                .has_active = false,
            };
        }

        pub fn push(self: *Self, pt: PvtPoint) bool {
            if (self.count >= CAP) return false;
            self.items[self.tail] = pt;
            self.tail = (self.tail + 1) % CAP;
            self.count += 1;
            if (!self.has_active) {
                self.has_active = true;
                self.seg_elapsed_s = 0.0;
            }
            return true;
        }

        pub fn tick1kHz(self: *Self, dt_tick_s: f64) InterpSample {
            if (self.count == 0) {
                return InterpSample{ .pos_rad = self.cur_p0, .vel_rad_s = 0.0, .acc_rad_s2 = 0.0 };
            }

            self.seg_elapsed_s += dt_tick_s;
            while (self.count > 0) {
                const target = self.items[self.head];
                if (self.seg_elapsed_s < target.dt_s - 1e-9) {
                    return evalCubicHermite(
                        self.cur_p0,
                        self.cur_v0,
                        target.pos_rad,
                        target.vel_rad_s,
                        target.dt_s,
                        self.seg_elapsed_s,
                    );
                }
                // Advance to next PVT segment
                self.seg_elapsed_s -= target.dt_s;
                self.cur_p0 = target.pos_rad;
                self.cur_v0 = target.vel_rad_s;
                self.head = (self.head + 1) % CAP;
                self.count -= 1;
            }

            self.has_active = false;
            self.seg_elapsed_s = 0.0;
            return InterpSample{ .pos_rad = self.cur_p0, .vel_rad_s = self.cur_v0, .acc_rad_s2 = 0.0 };
        }
    };
}

pub fn computeFeedforwardTorquePermille(dyn: JointDynamics, s: InterpSample) i16 {
    const sign_v: f64 = if (s.vel_rad_s > 1e-4) 1.0 else if (s.vel_rad_s < -1e-4) -1.0 else 0.0;
    const tau = dyn.inertia_kgm2 * s.acc_rad_s2 +
        dyn.viscous_b * s.vel_rad_s +
        dyn.coulomb_nm * sign_v +
        dyn.gravity_mgl * std.math.sin(s.pos_rad);

    const permille_f = (tau / dyn.rated_torque_nm) * 1000.0;
    const clamped = if (permille_f > 2000.0) 2000.0 else if (permille_f < -2000.0) -2000.0 else permille_f;
    return @intFromFloat(clamped);
}
