use glam::DVec3;

// Exact 4th-order Yoshida symplectic splitting constants (Yoshida 1990)
// cbrt(2) = 1.2599210498948731647672106072782
const CBRT2: f64 = 1.2599210498948732;
const W1: f64 = 1.0 / (2.0 - CBRT2);
const W0: f64 = -CBRT2 / (2.0 - CBRT2);

const C: [f64; 4] = [0.5 * W1, 0.5 * (W0 + W1), 0.5 * (W0 + W1), 0.5 * W1];
const D: [f64; 3] = [W1, W0, W1];

const G_SOLAR: f64 = 2.959122082855911e-4; // AU^3 / (M_sun * day^2)

#[derive(Clone, Copy)]
pub struct Body {
    pub q: DVec3, // position (AU)
    pub p: DVec3, // canonical momentum = m * v
    pub mass: f64,
}

pub fn outer_solar_system_6() -> [Body; 6] {
    // Sun + Jupiter + Saturn + Uranus + Neptune + Pluto (canonical q, p = m*v)
    let specs: [(f64, [f64; 3], [f64; 3]); 6] = [
        (1.00000597682, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]),
        (
            0.000954786104043,
            [-3.5023653, -3.8169847, -1.5507963],
            [0.00565429, -0.00412490, -0.00190589],
        ),
        (
            0.000285583733151,
            [9.0755314, -3.0458353, -1.6483708],
            [0.00168318, 0.00483525, 0.00192462],
        ),
        (
            0.0000437273164546,
            [8.3101420, -16.2901086, -7.2521278],
            [0.00354178, 0.00137102, 0.00055029],
        ),
        (
            0.0000517759138449,
            [11.4707666, -25.7294829, -10.8169456],
            [0.00288930, 0.00114527, 0.00039677],
        ),
        (
            7.69e-9,
            [-15.5387357, -25.2225594, -3.1902382],
            [0.00276725, -0.00170702, -0.00136504],
        ),
    ];

    let mut bodies = [Body {
        q: DVec3::ZERO,
        p: DVec3::ZERO,
        mass: 1.0,
    }; 6];

    let mut total_p = DVec3::ZERO;
    let mut total_m = 0.0;
    for (i, &(m, pos, vel)) in specs.iter().enumerate() {
        bodies[i] = Body {
            q: DVec3::from_array(pos),
            p: DVec3::from_array(vel) * m,
            mass: m,
        };
        total_p += bodies[i].p;
        total_m += m;
    }
    // Shift to zero total momentum (barycentric frame)
    for b in &mut bodies {
        b.p -= total_p * (b.mass / total_m);
    }
    bodies
}

#[inline]
fn kick_nbody(bodies: &mut [Body; 6], dt_kick: f64) {
    let mut forces = [DVec3::ZERO; 6];
    for i in 0..6 {
        for j in (i + 1)..6 {
            let dq = bodies[j].q - bodies[i].q;
            let r2 = dq.length_squared();
            let inv_r3 = G_SOLAR * bodies[i].mass * bodies[j].mass / (r2 * libm::sqrt(r2));
            let f = dq * inv_r3;
            forces[i] += f;
            forces[j] -= f;
        }
    }
    for i in 0..6 {
        bodies[i].p += forces[i] * dt_kick;
    }
}

#[inline]
fn drift_nbody(bodies: &mut [Body; 6], dt_drift: f64) {
    for b in bodies.iter_mut() {
        b.q += b.p * (dt_drift / b.mass);
    }
}

pub fn yoshida4_nbody_step(bodies: &mut [Body; 6], dt: f64) {
    // 4 drifts + 3 kicks (Yoshida 4th-order symplectic splitting)
    drift_nbody(bodies, C[0] * dt);
    kick_nbody(bodies, D[0] * dt);
    drift_nbody(bodies, C[1] * dt);
    kick_nbody(bodies, D[1] * dt);
    drift_nbody(bodies, C[2] * dt);
    kick_nbody(bodies, D[2] * dt);
    drift_nbody(bodies, C[3] * dt);
}

pub fn nbody_invariants(bodies: &[Body; 6]) -> (f64, DVec3) {
    let mut energy = 0.0;
    let mut ang_mom = DVec3::ZERO;
    for i in 0..6 {
        energy += 0.5 * bodies[i].p.length_squared() / bodies[i].mass;
        ang_mom += bodies[i].q.cross(bodies[i].p);
        for j in (i + 1)..6 {
            let r = (bodies[j].q - bodies[i].q).length();
            energy -= G_SOLAR * bodies[i].mass * bodies[j].mass / r;
        }
    }
    (energy, ang_mom)
}

#[derive(Clone, Copy)]
pub struct HenonHeilesState {
    pub qx: f64,
    pub qy: f64,
    pub px: f64,
    pub py: f64,
}

impl HenonHeilesState {
    #[inline]
    pub fn energy(&self) -> f64 {
        let t = 0.5 * (self.px * self.px + self.py * self.py);
        let v = 0.5 * (self.qx * self.qx + self.qy * self.qy)
            + self.qx * self.qx * self.qy
            - (1.0 / 3.0) * self.qy * self.qy * self.qy;
        t + v
    }
}

pub fn yoshida4_henon_step(s: &mut HenonHeilesState, dt: f64) {
    for sub in 0..3 {
        let c = C[sub] * dt;
        s.qx += c * s.px;
        s.qy += c * s.py;

        let d = D[sub] * dt;
        let fx = -(s.qx + 2.0 * s.qx * s.qy);
        let fy = -(s.qy + s.qx * s.qx - s.qy * s.qy);
        s.px += d * fx;
        s.py += d * fy;
    }
    let c3 = C[3] * dt;
    s.qx += c3 * s.px;
    s.qy += c3 * s.py;
}
