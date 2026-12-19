use glam::Vec3;
use crate::wind::WindField;

pub const NUM_TETHER_NODES: usize = 36;
pub const NUM_BRIDLE_LINES: usize = 4;

pub struct TetherSystem {
    pub pos: [Vec3; NUM_TETHER_NODES],
    pub prev_pos: [Vec3; NUM_TETHER_NODES],
    pub inv_mass: [f32; NUM_TETHER_NODES],
    pub total_length: f32,
    pub cable_diameter: f32,
    pub last_tension: f32,
    pub harvested_energy_j: f64,
    pub bridle_rest_len: f32,
    pub bridle_tension: [f32; NUM_BRIDLE_LINES],
}

impl TetherSystem {
    pub fn new(initial_length: f32, kite_confluence_pos: Vec3) -> Self {
        let mut pos = [Vec3::ZERO; NUM_TETHER_NODES];
        let mut prev_pos = [Vec3::ZERO; NUM_TETHER_NODES];
        let mut inv_mass = [0.0f32; NUM_TETHER_NODES];

        let cable_diameter = 0.0085; // 8.5 mm Dyneema tether
        let linear_density = 0.052; // kg/m
        let seg_len = initial_length / (NUM_TETHER_NODES as f32 - 1.0);
        let node_mass = (linear_density * seg_len).max(0.06);

        for i in 0..NUM_TETHER_NODES {
            let t = i as f32 / (NUM_TETHER_NODES as f32 - 1.0);
            // Slight initial catenary sag
            let mut p = kite_confluence_pos * t;
            p.z -= 1.8 * t * (1.0 - t);
            pos[i] = p;
            prev_pos[i] = p;
            inv_mass[i] = if i == 0 { 0.0 } else { 1.0 / node_mass };
        }

        Self {
            pos,
            prev_pos,
            inv_mass,
            total_length: initial_length,
            cable_diameter,
            last_tension: 0.0,
            harvested_energy_j: 0.0,
            bridle_rest_len: 5.2,
            bridle_tension: [0.0; NUM_BRIDLE_LINES],
        }
    }

    /// Advances Verlet tether nodes under gravity, quadratic aerodynamic cable drag,
    /// winch reel-out/in speed, and couples bridle lines to the parafoil canopy.
    pub fn step(
        &mut self,
        wind: &WindField,
        time: f32,
        dt: f32,
        reel_speed: f32,
        bridle_world_anchors: &[Vec3; NUM_BRIDLE_LINES],
        bridle_forces_on_kite: &mut [Vec3; NUM_BRIDLE_LINES],
    ) {
        self.total_length = (self.total_length + reel_speed * dt).clamp(45.0, 260.0);
        let seg_len = self.total_length / (NUM_TETHER_NODES as f32 - 1.0);

        // 1. Verlet integration + gravity + quadratic cylinder aero drag per segment
        let cd_cable = 1.15;
        let drag_coeff = 0.5 * wind.air_density * cd_cable * self.cable_diameter * seg_len;

        // Node 0 is anchored at ground winch (0, 0, 0)
        self.pos[0] = Vec3::ZERO;
        self.prev_pos[0] = Vec3::ZERO;

        for i in 1..NUM_TETHER_NODES {
            let p = self.pos[i];
            let vel = (p - self.prev_pos[i]) / dt;
            self.prev_pos[i] = p;

            // Tangent direction along tether
            let tang = if i + 1 < NUM_TETHER_NODES {
                (self.pos[i + 1] - self.pos[i - 1]).normalize_or_zero()
            } else {
                (p - self.pos[i - 1]).normalize_or_zero()
            };

            let w = wind.sample(p, time);
            let v_rel = w - vel;
            let v_perp = v_rel - tang * v_rel.dot(tang);
            let v_perp_len = v_perp.length();
            let f_drag = v_perp * (drag_coeff * v_perp_len);

            let mass = 1.0 / self.inv_mass[i];
            let acc = Vec3::new(0.0, 0.0, -9.81) + f_drag / mass;
            // Subtle numerical damping for high-frequency longitudinal modes
            self.pos[i] = p + (p - self.prev_pos[i]) * 0.998 + acc * (dt * dt);
        }

        // 2. XPBD / PBD inextensible cable + bridle coupling solver
        let k_bridle = 18000.0; // N/m axial bridle stiffness
        let mut junction_impulse = Vec3::ZERO;
        let j_idx = NUM_TETHER_NODES - 1;

        for _iter in 0..10 {
            for i in 0..(NUM_TETHER_NODES - 1) {
                let d = self.pos[i + 1] - self.pos[i];
                let len = d.length();
                if len > 1e-6 {
                    let err = len - seg_len;
                    let w_sum = self.inv_mass[i] + self.inv_mass[i + 1];
                    if w_sum > 0.0 {
                        let corr = d * ((err / len) / w_sum);
                        self.pos[i] += corr * self.inv_mass[i];
                        self.pos[i + 1] -= corr * self.inv_mass[i + 1];
                    }
                }
            }
        }

        // Elastic bridle attachment forces between confluence junction and canopy attachment points
        let j_pos = self.pos[j_idx];
        let j_vel = (j_pos - self.prev_pos[j_idx]) / dt;
        for b in 0..NUM_BRIDLE_LINES {
            let anchor = bridle_world_anchors[b];
            let delta = anchor - j_pos;
            let len = delta.length();
            if len > self.bridle_rest_len && len > 1e-5 {
                let dir = delta / len;
                let stretch = len - self.bridle_rest_len;
                let tension = k_bridle * stretch - 45.0 * j_vel.dot(dir);
                let tension = tension.max(0.0);
                self.bridle_tension[b] = tension;
                let f_vec = dir * tension;
                junction_impulse += f_vec;
                bridle_forces_on_kite[b] = -f_vec;
            } else {
                self.bridle_tension[b] = 0.0;
                bridle_forces_on_kite[b] = Vec3::ZERO;
            }
        }

        // Apply bridle pull onto confluence node
        self.pos[j_idx] += junction_impulse * (self.inv_mass[j_idx] * dt * dt);

        // Winch tension & mechanical power integration
        let base_stretch = ((self.pos[1] - self.pos[0]).length() - seg_len).max(0.0);
        let bridle_sum: f32 = self.bridle_tension.iter().sum();
        self.last_tension = (bridle_sum * 0.85 + base_stretch * 45000.0).max(0.0);
        self.harvested_energy_j += (self.last_tension * reel_speed) as f64 * (dt as f64);
    }
}
