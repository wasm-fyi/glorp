use glam::{Mat3, Quat, Vec3};
use crate::aero::{compute_panel_forces_simd, parafoil_polar, CanopyPanel, NUM_PANELS};
use crate::tether::{TetherSystem, NUM_BRIDLE_LINES};
use crate::wind::WindField;

pub struct Parafoil {
    pub pos: Vec3,
    pub vel: Vec3,
    pub rot: Quat, // local frame: +X forward (nose), +Y left wingtip, +Z up
    pub omega: Vec3,
    pub mass: f32,
    pub inv_inertia_local: Vec3,
    pub panels: [CanopyPanel; NUM_PANELS],
    pub bridle_local: [Vec3; NUM_BRIDLE_LINES],
    pub brake_left: f32,
    pub brake_right: f32,
    pub depower: f32,
}

impl Parafoil {
    pub fn new(pos: Vec3) -> Self {
        let mut panels = [CanopyPanel {
            local_pos: Vec3::ZERO,
            area: 1.0,
            chord: 2.2,
            dihedral: 0.0,
            is_left: true,
        }; NUM_PANELS];

        // 12 spanwise ram-air cells across 9.6 m span (arch curvature)
        let span = 9.6f32;
        let dy = span / (NUM_PANELS as f32);
        for i in 0..NUM_PANELS {
            let y = -0.5 * span + (i as f32 + 0.5) * dy;
            let frac = (2.0 * y) / span; // -1..+1
            let arch_z = -0.65 * frac * frac;
            let dihedral = -0.38 * frac;
            let chord = 2.4 * (1.0 - 0.25 * frac * frac);
            panels[i] = CanopyPanel {
                local_pos: Vec3::new(0.15 * (1.0 - frac * frac), y, arch_z),
                area: dy * chord,
                chord,
                dihedral,
                is_left: y >= 0.0,
            };
        }

        // 4 bridle attachment risers under the canopy
        let bridle_local = [
            Vec3::new(0.55, 1.4, -0.35),  // Left Front
            Vec3::new(0.55, -1.4, -0.35), // Right Front
            Vec3::new(-0.55, 1.4, -0.35), // Left Rear
            Vec3::new(-0.55, -1.4, -0.35),// Right Rear
        ];

        let mass = 16.5; // kg (canopy + lines + airborne sensors)
        let inv_inertia_local = Vec3::new(1.0 / 68.0, 1.0 / 26.0, 1.0 / 82.0);

        // Initial orientation: pitched slightly down toward crosswind flight
        let rot = Quat::from_euler(glam::EulerRot::ZYX, 0.25, 0.35, 0.0);

        Self {
            pos,
            vel: Vec3::new(2.0, 8.5, 4.0),
            rot,
            omega: Vec3::ZERO,
            mass,
            inv_inertia_local,
            panels,
            bridle_local,
            brake_left: 0.0,
            brake_right: 0.0,
            depower: 0.0,
        }
    }

    pub fn update_controller(&mut self, time: f32, tether_len: f32) {
        // Figure-8 crosswind flight guidance + pumping reel-out/in cycle
        let cycle_t = time % 18.0;
        let is_reelin = cycle_t >= 12.5 && tether_len > 65.0;

        let target_y = if is_reelin {
            0.0
        } else {
            28.0 * libm::sinf(time * 0.72)
        };
        let target_z = if is_reelin {
            0.78 * tether_len
        } else {
            0.48 * tether_len + 8.0 * libm::sinf(time * 1.44)
        };

        let target_dir = (Vec3::new(0.82 * tether_len, target_y, target_z) - self.pos).normalize_or_zero();
        let left = self.rot * Vec3::Y;

        let yaw_err = target_dir.dot(left);
        let turn_cmd = (yaw_err * 1.4).clamp(-0.65, 0.65);

        self.brake_left = turn_cmd.max(0.0);
        self.brake_right = (-turn_cmd).max(0.0);
        self.depower = if is_reelin { 0.85 } else { 0.12 };
    }

    pub fn step(
        &mut self,
        wind: &WindField,
        tether: &mut TetherSystem,
        time: f32,
        dt: f32,
        reel_speed: f32,
    ) {
        let r_mat = Mat3::from_quat(self.rot);
        let mut bridle_world = [Vec3::ZERO; NUM_BRIDLE_LINES];
        for b in 0..NUM_BRIDLE_LINES {
            bridle_world[b] = self.pos + r_mat * self.bridle_local[b];
        }

        let mut bridle_forces = [Vec3::ZERO; NUM_BRIDLE_LINES];
        tether.step(wind, time, dt, reel_speed, &bridle_world, &mut bridle_forces);

        // Compute aerodynamic forces across all 12 spanwise canopy panels using SIMD128
        let mut v_rel_arr = [Vec3::ZERO; NUM_PANELS];
        let mut cl_arr = [0.0f32; NUM_PANELS];
        let mut cd_arr = [0.0f32; NUM_PANELS];
        let mut area_arr = [0.0f32; NUM_PANELS];
        let mut lift_dirs = [Vec3::ZERO; NUM_PANELS];
        let mut drag_dirs = [Vec3::ZERO; NUM_PANELS];

        for i in 0..NUM_PANELS {
            let p = &self.panels[i];
            let r_w = r_mat * p.local_pos;
            let p_world = self.pos + r_w;
            let v_panel = self.vel + self.omega.cross(r_w);
            let w_vec = wind.sample(p_world, time);
            let v_app = w_vec - v_panel;
            v_rel_arr[i] = v_app;
            area_arr[i] = p.area;

            // Panel local normal tilted by arch dihedral
            let n_local = Vec3::new(0.0, libm::sinf(p.dihedral), libm::cosf(p.dihedral));
            let n_world = (r_mat * n_local).normalize_or_zero();
            let chord_world = r_mat * Vec3::X;
            let span_world = n_world.cross(chord_world).normalize_or_zero();

            let v_in_plane = v_app - span_world * v_app.dot(span_world);
            let v_len = v_in_plane.length();
            if v_len > 1e-4 {
                let flow_dir = v_in_plane / v_len;
                drag_dirs[i] = flow_dir;
                lift_dirs[i] = span_world.cross(flow_dir).normalize_or_zero();
                let sin_a = (-flow_dir.dot(n_world)).clamp(-1.0, 1.0);
                let alpha = libm::asinf(sin_a);
                let brake = if p.is_left { self.brake_left } else { self.brake_right };
                let (cl, cd) = parafoil_polar(alpha, brake, self.depower);
                cl_arr[i] = cl;
                cd_arr[i] = cd;
            }
        }

        let mut qa_arr = [0.0f32; NUM_PANELS];
        let mut fl_arr = [0.0f32; NUM_PANELS];
        let mut fd_arr = [0.0f32; NUM_PANELS];
        compute_panel_forces_simd(
            &v_rel_arr,
            &cl_arr,
            &cd_arr,
            &area_arr,
            wind.air_density,
            &mut qa_arr,
            &mut fl_arr,
            &mut fd_arr,
        );

        let mut net_force = Vec3::new(0.0, 0.0, -self.mass * 9.81);
        let mut net_torque = Vec3::ZERO;

        for i in 0..NUM_PANELS {
            let f_panel = lift_dirs[i] * fl_arr[i] + drag_dirs[i] * fd_arr[i];
            let r_w = r_mat * self.panels[i].local_pos;
            net_force += f_panel;
            net_torque += r_w.cross(f_panel);
        }

        // Add bridle tension forces & moments
        for b in 0..NUM_BRIDLE_LINES {
            let f_b = bridle_forces[b];
            let r_w = r_mat * self.bridle_local[b];
            net_force += f_b;
            net_torque += r_w.cross(f_b);
        }

        // Vertical tail stabilizer & aerodynamic angular damping
        net_torque -= r_mat * (Vec3::new(14.0, 18.0, 22.0) * (r_mat.transpose() * self.omega));

        // Symplectic Euler integration
        self.vel += (net_force / self.mass) * dt;
        self.vel *= 0.9995;
        self.pos += self.vel * dt;
        if self.pos.z < 5.0 {
            self.pos.z = 5.0;
            if self.vel.z < 0.0 {
                self.vel.z = 0.0;
            }
        }

        let inv_i_w = r_mat * Mat3::from_diagonal(self.inv_inertia_local) * r_mat.transpose();
        self.omega += (inv_i_w * net_torque) * dt;
        let half_dt = 0.5 * dt;
        let dq = Quat::from_xyzw(
            self.omega.x * half_dt,
            self.omega.y * half_dt,
            self.omega.z * half_dt,
            0.0,
        ) * self.rot;
        self.rot = (self.rot + dq).normalize();
    }
}
