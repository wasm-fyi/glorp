use libm::{atan2, fabs, tan};
use nalgebra::{Matrix3, UnitQuaternion, Vector3};

use crate::pacejka::{eval_combined_tire, PacejkaParams};
use crate::terrain::raycast_ground;

#[derive(Copy, Clone)]
pub struct WheelState {
    pub hardpoint_local: Vector3<f64>,
    pub rest_length: f64,
    pub radius: f64,
    pub k_spring: f64,
    pub c_compress: f64,
    pub c_rebound: f64,
    pub inertia: f64,

    pub compression: f64,
    pub prev_compression: f64,
    pub grounded: bool,
    pub steer_angle: f64,
    pub omega: f64,
    pub fz: f64,
    pub fx: f64,
    pub fy: f64,
    pub slip_ratio: f64,
    pub slip_angle: f64,
}

impl WheelState {
    pub fn new(hardpoint_local: Vector3<f64>, k_spring: f64, c_comp: f64, c_reb: f64) -> Self {
        Self {
            hardpoint_local,
            rest_length: 0.36,
            radius: 0.33,
            k_spring,
            c_compress: c_comp,
            c_rebound: c_reb,
            inertia: 1.35,
            compression: 0.0,
            prev_compression: 0.0,
            grounded: false,
            steer_angle: 0.0,
            omega: 0.0,
            fz: 0.0,
            fx: 0.0,
            fy: 0.0,
            slip_ratio: 0.0,
            slip_angle: 0.0,
        }
    }
}

pub struct Vehicle {
    pub pos: Vector3<f64>,
    pub vel: Vector3<f64>,
    pub rot: UnitQuaternion<f64>,
    pub ang_vel: Vector3<f64>,
    pub mass: f64,
    pub inv_mass: f64,
    pub inv_inertia_body: Matrix3<f64>,
    pub wheels: [WheelState; 4], // 0: FL, 1: FR, 2: RL, 3: RR
    pub tire_params: PacejkaParams,
    pub arb_front: f64,
    pub arb_rear: f64,
    pub wheelbase: f64,
    pub track_width: f64,
}

impl Vehicle {
    pub fn new_sedan(start_pos: Vector3<f64>) -> Self {
        let mass = 1420.0;
        let ixx = 580.0;
        let iyy = 2450.0;
        let izz = 2620.0;
        let inv_inertia_body = Matrix3::new(
            1.0 / ixx, 0.0, 0.0,
            0.0, 1.0 / iyy, 0.0,
            0.0, 0.0, 1.0 / izz,
        );

        let wheelbase = 2.72;
        let track = 1.56;
        let xf = 1.28;
        let xr = -1.44;
        let z_half = 0.5 * track;
        let y_hp = -0.18;

        let wheels = [
            WheelState::new(Vector3::new(xf, y_hp, -z_half), 34000.0, 3200.0, 4100.0), // FL
            WheelState::new(Vector3::new(xf, y_hp,  z_half), 34000.0, 3200.0, 4100.0), // FR
            WheelState::new(Vector3::new(xr, y_hp, -z_half), 30000.0, 2900.0, 3700.0), // RL
            WheelState::new(Vector3::new(xr, y_hp,  z_half), 30000.0, 2900.0, 3700.0), // RR
        ];

        Self {
            pos: start_pos,
            vel: Vector3::zeros(),
            rot: UnitQuaternion::identity(),
            ang_vel: Vector3::zeros(),
            mass,
            inv_mass: 1.0 / mass,
            inv_inertia_body,
            wheels,
            tire_params: PacejkaParams::sport_tire(),
            arb_front: 11500.0,
            arb_rear: 8500.0,
            wheelbase,
            track_width: track,
        }
    }

    pub fn step(&mut self, dt: f64, throttle: f64, brake: f64, steer_cmd: f64) {
        let r_mat = self.rot.to_rotation_matrix();
        let down_w = r_mat * Vector3::new(0.0, -1.0, 0.0);
        let fwd_chassis = r_mat * Vector3::new(1.0, 0.0, 0.0);
        let right_chassis = r_mat * Vector3::new(0.0, 0.0, 1.0);

        // Ackermann front steering geometry
        if fabs(steer_cmd) > 1e-4 {
            let turn_r = self.wheelbase / tan(fabs(steer_cmd));
            let inner = atan2(self.wheelbase, (turn_r - 0.5 * self.track_width).max(0.4));
            let outer = atan2(self.wheelbase, turn_r + 0.5 * self.track_width);
            if steer_cmd > 0.0 {
                self.wheels[0].steer_angle = outer;
                self.wheels[1].steer_angle = inner;
            } else {
                self.wheels[0].steer_angle = -inner;
                self.wheels[1].steer_angle = -outer;
            }
        } else {
            self.wheels[0].steer_angle = 0.0;
            self.wheels[1].steer_angle = 0.0;
        }
        self.wheels[2].steer_angle = 0.0;
        self.wheels[3].steer_angle = 0.0;

        let mut total_force = Vector3::new(0.0, -9.80665 * self.mass, 0.0);
        let mut total_torque = Vector3::zeros();

        // Aerodynamic drag & downforce
        let v_sq = self.vel.norm_squared();
        if v_sq > 1e-4 {
            let v_mag = libm::sqrt(v_sq);
            let drag = -0.38 * v_mag * self.vel;
            let downforce = Vector3::new(0.0, -0.45 * v_sq, 0.0);
            total_force += drag + downforce;
        }

        // First pass: raycast suspension & Hooke spring-damper compression
        let mut hits = [None; 4];
        let mut spring_forces = [0.0f64; 4];
        for i in 0..4 {
            let w = &mut self.wheels[i];
            w.prev_compression = w.compression;
            let hp_w = self.pos + r_mat * w.hardpoint_local;
            let ray_len = w.rest_length + w.radius;
            if let Some(hit) = raycast_ground(hp_w, down_w, ray_len) {
                let comp = (ray_len - hit.distance).clamp(0.0, w.rest_length);
                let comp_vel = (comp - w.prev_compression) / dt;
                let c_damp = if comp_vel >= 0.0 { w.c_compress } else { w.c_rebound };
                let f_susp = (w.k_spring * comp + c_damp * comp_vel).max(0.0);
                w.compression = comp;
                w.grounded = true;
                spring_forces[i] = f_susp;
                hits[i] = Some(hit);
            } else {
                w.compression = 0.0;
                w.grounded = false;
                w.fz = 0.0;
                w.fx = 0.0;
                w.fy = 0.0;
            }
        }

        // Anti-roll bar coupling between left/right wheels on front (0-1) and rear (2-3) axles
        if self.wheels[0].grounded && self.wheels[1].grounded {
            let arb_f = self.arb_front * (self.wheels[0].compression - self.wheels[1].compression);
            spring_forces[0] = (spring_forces[0] + arb_f).max(0.0);
            spring_forces[1] = (spring_forces[1] - arb_f).max(0.0);
        }
        if self.wheels[2].grounded && self.wheels[3].grounded {
            let arb_r = self.arb_rear * (self.wheels[2].compression - self.wheels[3].compression);
            spring_forces[2] = (spring_forces[2] + arb_r).max(0.0);
            spring_forces[3] = (spring_forces[3] - arb_r).max(0.0);
        }

        // Second pass: Pacejka tire traction & wheel spin integration (AWD 40/60 split)
        for i in 0..4 {
            let w = &mut self.wheels[i];
            let drive_split = if i < 2 { 0.20 } else { 0.30 };
            let drive_torque = throttle * 1650.0 * drive_split;
            let brake_torque = brake * (if i < 2 { 1350.0 } else { 850.0 });

            if let Some(hit) = hits[i] {
                let n_w = hit.normal;
                let f_susp_vec = -down_w * spring_forces[i];
                let fz = f_susp_vec.dot(&n_w).max(0.0);
                w.fz = fz;

                // Steered wheel forward/right basis projected onto ground plane
                let rot_steer = UnitQuaternion::from_axis_angle(&Vector3::y_axis(), w.steer_angle);
                let w_fwd_local = rot_steer * Vector3::new(1.0, 0.0, 0.0);
                let w_fwd_raw = r_mat * w_fwd_local;
                let mut w_fwd = w_fwd_raw - n_w * w_fwd_raw.dot(&n_w);
                if w_fwd.norm_squared() > 1e-8 {
                    w_fwd.normalize_mut();
                } else {
                    w_fwd = fwd_chassis;
                }
                let mut w_right = n_w.cross(&w_fwd);
                if w_right.norm_squared() > 1e-8 {
                    w_right.normalize_mut();
                } else {
                    w_right = right_chassis;
                }

                let r_patch = hit.point - self.pos;
                let v_patch = self.vel + self.ang_vel.cross(&r_patch);
                let v_long = v_patch.dot(&w_fwd);
                let v_lat = v_patch.dot(&w_right);

                let v_wheel = w.omega * w.radius;
                let denom_long = fabs(v_long).max(fabs(v_wheel)).max(0.6);
                let kappa = ((v_wheel - v_long) / denom_long).clamp(-1.0, 1.0);
                let alpha = -atan2(v_lat, fabs(v_long).max(0.8));

                let (fx, fy) = eval_combined_tire(&self.tire_params, fz, kappa, alpha, hit.mu);
                w.fx = fx;
                w.fy = fy;
                w.slip_ratio = kappa;
                w.slip_angle = alpha;

                let f_tire_w = w_fwd * fx + w_right * fy;
                let f_total_wheel = n_w * fz + f_tire_w;
                total_force += f_total_wheel;
                total_torque += r_patch.cross(&f_total_wheel);

                // Wheel rotational dynamics with simple ABS clamp when braking
                let brk_sign = if w.omega > 0.05 {
                    -1.0
                } else if w.omega < -0.05 {
                    1.0
                } else {
                    0.0
                };
                let net_tau = drive_torque + brk_sign * brake_torque - fx * w.radius - 0.15 * w.omega;
                w.omega += (net_tau / w.inertia) * dt;
                if brake > 0.1 && fabs(v_long) < 0.3 && fabs(w.omega) < 1.0 {
                    w.omega *= 0.85;
                }
            } else {
                let net_tau = drive_torque - 0.25 * w.omega;
                w.omega += (net_tau / w.inertia) * dt;
                w.slip_ratio = 0.0;
                w.slip_angle = 0.0;
            }
        }

        // Semi-implicit Euler 6-DOF integration
        self.vel += total_force * (self.inv_mass * dt);
        self.pos += self.vel * dt;

        let inv_i_w = r_mat.matrix() * self.inv_inertia_body * r_mat.matrix().transpose();
        self.ang_vel += (inv_i_w * total_torque) * dt;

        let ang_speed = self.ang_vel.norm();
        if ang_speed > 1e-12 {
            let dq = UnitQuaternion::from_scaled_axis(self.ang_vel * dt);
            self.rot = dq * self.rot;
            self.rot.renormalize();
        }
    }
}
