const std = @import("std");

pub const JointParams = struct {
    inertia: f64, // J (kg*m^2)
    viscous: f64, // b (N*m*s/rad)
    coulomb: f64, // tau_c (N*m)
    kt_gear: f64, // torque gain
};

pub const JointState = struct {
    pos: f64 = 0.0,
    vel: f64 = 0.0,

    pub fn step(self: *JointState, params: JointParams, cmd_voltage: f64, load_torque: f64, dt: f64) void {
        // Trapezoidal / RK2 integration of robotic joint with viscous + smooth Coulomb friction
        const k1 = self.accel(params, self.vel, cmd_voltage, load_torque);
        const v_mid = self.vel + 0.5 * dt * k1;
        const k2 = self.accel(params, v_mid, cmd_voltage, load_torque);

        const prev_vel = self.vel;
        self.vel += dt * k2;
        self.pos += 0.5 * dt * (prev_vel + self.vel);
    }

    fn accel(_: *const JointState, params: JointParams, v: f64, cmd: f64, load_torque: f64) f64 {
        // Smooth tanh approximation of Coulomb friction around zero velocity
        const friction = params.viscous * v + params.coulomb * std.math.tanh(v * 25.0);
        const drive = params.kt_gear * cmd;
        return (drive - friction - load_torque) / params.inertia;
    }
};
