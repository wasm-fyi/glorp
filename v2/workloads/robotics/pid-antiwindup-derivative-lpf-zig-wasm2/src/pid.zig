const std = @import("std");

pub const PidConfig = struct {
    kp: f64,
    ki: f64,
    kd: f64,
    b_sp: f64, // Setpoint weight for proportional term [0..1]
    c_sp: f64, // Setpoint weight for derivative term (0 => derivative-on-measurement)
    tau_d: f64, // 1st-order D-filter time constant (s)
    kb: f64, // Back-calculation anti-windup tracking gain (1/Tt)
    u_min: f64,
    u_max: f64,
    dt: f64,
};

pub const PidState = struct {
    i_term: f64 = 0.0,
    d_filt: f64 = 0.0,
    prev_ed: f64 = 0.0,
    last_p: f64 = 0.0,
    last_d: f64 = 0.0,
    last_u_raw: f64 = 0.0,
    last_u_sat: f64 = 0.0,
    sat_ticks: u32 = 0,
    initialized: bool = false,

    pub fn reset(self: *PidState) void {
        self.* = .{};
    }

    pub fn step(self: *PidState, cfg: PidConfig, setpoint: f64, meas: f64) f64 {
        const ep = cfg.b_sp * setpoint - meas;
        const p_term = cfg.kp * ep;

        const ed = cfg.c_sp * setpoint - meas;
        if (!self.initialized) {
            self.prev_ed = ed;
            self.initialized = true;
        }

        const denom = cfg.tau_d + cfg.dt;
        const d_term = if (denom > 1e-12) blk: {
            const alpha = cfg.tau_d / denom;
            const beta = cfg.kd / denom;
            break :blk alpha * self.d_filt + beta * (ed - self.prev_ed);
        } else 0.0;

        self.d_filt = d_term;
        self.prev_ed = ed;

        const u_raw = p_term + self.i_term + d_term;
        const u_sat = std.math.clamp(u_raw, cfg.u_min, cfg.u_max);

        if (u_sat != u_raw) {
            self.sat_ticks += 1;
        }

        // Back-calculation anti-windup: drive i_term back when actuator saturates
        const err_i = setpoint - meas;
        const aw_feedback = cfg.kb * (u_sat - u_raw);
        self.i_term += (cfg.ki * err_i + aw_feedback) * cfg.dt;

        self.last_p = p_term;
        self.last_d = d_term;
        self.last_u_raw = u_raw;
        self.last_u_sat = u_sat;
        return u_sat;
    }
};
