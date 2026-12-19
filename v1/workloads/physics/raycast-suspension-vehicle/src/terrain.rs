use libm::{cos, sin, tanh};
use nalgebra::Vector3;

#[derive(Copy, Clone)]
pub struct GroundSample {
    pub height: f64,
    pub normal: Vector3<f64>,
    pub mu: f64,
}

#[derive(Copy, Clone)]
pub struct RaycastHit {
    pub distance: f64,
    pub point: Vector3<f64>,
    pub normal: Vector3<f64>,
    pub mu: f64,
}

#[inline]
fn smoothstep(edge0: f64, edge1: f64, x: f64) -> f64 {
    let mut t = (x - edge0) / (edge1 - edge0);
    if t < 0.0 { t = 0.0; }
    if t > 1.0 { t = 1.0; }
    t * t * (3.0 - 2.0 * t)
}

pub fn sample_track(x: f64, z: f64) -> GroundSample {
    // 1. Speed-bump / suspension ripple strip in x in [18, 34]
    let bump_env = smoothstep(16.0, 19.0, x) * (1.0 - smoothstep(33.0, 36.0, x));
    let h_bump = 0.065 * bump_env * sin(1.8 * (x - 18.0));

    // 2. Banked road crown & turn camber for x > 50
    let bank_env = smoothstep(48.0, 62.0, x);
    let h_bank = bank_env * (0.018 * z * z + 0.08 * z);

    // 3. Gentle rolling crest beyond x = 70
    let crest_env = smoothstep(68.0, 82.0, x);
    let h_crest = 0.35 * crest_env * sin(0.06 * (x - 68.0));

    let height = h_bump + h_bank + h_crest;

    // Finite-difference surface normal (analytic-grade central diff)
    let eps = 1e-3;
    let hx1 = 0.065 * smoothstep(16.0, 19.0, x + eps) * (1.0 - smoothstep(33.0, 36.0, x + eps)) * sin(1.8 * (x + eps - 18.0))
        + 0.35 * smoothstep(68.0, 82.0, x + eps) * sin(0.06 * (x + eps - 68.0));
    let hx0 = 0.065 * smoothstep(16.0, 19.0, x - eps) * (1.0 - smoothstep(33.0, 36.0, x - eps)) * sin(1.8 * (x - eps - 18.0))
        + 0.35 * smoothstep(68.0, 82.0, x - eps) * sin(0.06 * (x - eps - 68.0));
    let dh_dx = (hx1 - hx0) / (2.0 * eps);
    let dh_dz = bank_env * (0.036 * z + 0.08);

    let normal = Vector3::new(-dh_dx, 1.0, -dh_dz).normalize();

    // Split-mu wet/gravel zone on left side for x in [36, 52], z > 0.2
    let wet_x = smoothstep(35.0, 37.0, x) * (1.0 - smoothstep(51.0, 53.0, x));
    let wet_z = 0.5 * (1.0 + tanh(4.0 * (z - 0.2)));
    let mu = 1.0 - 0.42 * wet_x * wet_z;

    let _ = cos(0.0);
    GroundSample { height, normal, mu }
}

pub fn raycast_ground(origin: Vector3<f64>, dir: Vector3<f64>, max_dist: f64) -> Option<RaycastHit> {
    // March & bisect along suspension ray against procedural track heightfield
    let steps = 8usize;
    let ds = max_dist / (steps as f64);

    let mut t_prev = 0.0;
    let p0 = origin;
    let mut f_prev = p0.y - sample_track(p0.x, p0.z).height;
    if f_prev <= 0.0 {
        let g = sample_track(p0.x, p0.z);
        return Some(RaycastHit {
            distance: 0.0,
            point: p0,
            normal: g.normal,
            mu: g.mu,
        });
    }

    for i in 1..=steps {
        let t = (i as f64) * ds;
        let p = origin + dir * t;
        let f = p.y - sample_track(p.x, p.z).height;
        if f <= 0.0 {
            let mut a = t_prev;
            let mut b = t;
            for _ in 0..8 {
                let m = 0.5 * (a + b);
                let pm = origin + dir * m;
                let fm = pm.y - sample_track(pm.x, pm.z).height;
                if fm > 0.0 {
                    a = m;
                } else {
                    b = m;
                }
            }
            let t_hit = 0.5 * (a + b);
            let p_hit = origin + dir * t_hit;
            let g = sample_track(p_hit.x, p_hit.z);
            return Some(RaycastHit {
                distance: t_hit,
                point: p_hit,
                normal: g.normal,
                mu: g.mu,
            });
        }
        t_prev = t;
        f_prev = f;
    }

    let _ = f_prev;
    None
}
