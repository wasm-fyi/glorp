use nalgebra::SVector;
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};

pub type Config6D = [f64; 6];

#[derive(Clone, Copy)]
pub struct SphereObs {
    pub center: [f64; 3],
    pub radius: f64,
}

#[derive(Clone, Copy)]
pub struct BoxObs {
    pub min: [f64; 3],
    pub max: [f64; 3],
}

pub struct PlanningScene {
    pub start: Config6D,
    pub goal: Config6D,
    pub spheres: Vec<SphereObs>,
    pub boxes: Vec<BoxObs>,
    pub q_min: Config6D,
    pub q_max: Config6D,
}

pub fn build_cspace_scene(scene_id: usize) -> PlanningScene {
    let q_min = [-2.4, -1.4, -2.0, -2.2, -2.4, -2.2];
    let q_max = [2.4, 1.4, 2.0, 2.2, 2.4, 2.2];

    if scene_id == 0 {
        PlanningScene {
            start: [-1.15, 0.25, 0.55, -0.25, 0.0, 0.15],
            goal: [1.15, 0.30, 0.50, -0.20, 0.1, 0.10],
            spheres: vec![
                SphereObs { center: [0.42, 0.35, 0.45], radius: 0.16 },
                SphereObs { center: [0.55, -0.30, 0.38], radius: 0.15 },
            ],
            boxes: vec![
                BoxObs { min: [0.22, -0.07, 0.0], max: [0.85, 0.07, 0.62] },
            ],
            q_min,
            q_max,
        }
    } else if scene_id == 1 {
        PlanningScene {
            start: [-0.85, 0.65, 0.25, -0.15, 0.2, 0.10],
            goal: [0.95, 0.55, 0.35, -0.25, -0.2, 0.20],
            spheres: vec![
                SphereObs { center: [0.45, 0.0, 0.32], radius: 0.17 },
                SphereObs { center: [0.35, 0.40, 0.50], radius: 0.13 },
                SphereObs { center: [0.35, -0.40, 0.50], radius: 0.13 },
            ],
            boxes: vec![
                BoxObs { min: [0.25, -0.60, 0.58], max: [0.75, 0.60, 0.78] },
            ],
            q_min,
            q_max,
        }
    } else {
        PlanningScene {
            start: [-1.40, 0.10, 0.75, -0.40, 0.1, 0.25],
            goal: [1.30, -0.20, 0.60, -0.10, -0.3, -0.15],
            spheres: vec![
                SphereObs { center: [0.48, 0.18, 0.52], radius: 0.15 },
                SphereObs { center: [0.52, -0.22, 0.46], radius: 0.15 },
            ],
            boxes: vec![
                BoxObs { min: [0.38, -0.55, 0.36], max: [0.82, 0.55, 0.46] },
                BoxObs { min: [0.38, -0.06, 0.0], max: [0.82, 0.06, 0.38] },
            ],
            q_min,
            q_max,
        }
    }
}

#[inline]
fn rot_z(a: f64, p: [f64; 3]) -> [f64; 3] {
    let (s, c) = libm::sincos(a);
    [c * p[0] - s * p[1], s * p[0] + c * p[1], p[2]]
}

#[inline]
fn rot_y(a: f64, p: [f64; 3]) -> [f64; 3] {
    let (s, c) = libm::sincos(a);
    [c * p[0] + s * p[2], p[1], -s * p[0] + c * p[2]]
}

fn arm_link_points(q: &Config6D) -> [[f64; 3]; 7] {
    // Forward kinematics of 6-DOF arm returning 7 key collision points along links
    let p0 = [0.0, 0.0, 0.26];
    let v1 = rot_z(q[0], rot_y(q[1], [0.0, 0.0, 0.38]));
    let p1 = [p0[0] + v1[0], p0[1] + v1[1], p0[2] + v1[2]];
    let p_mid1 = [0.5 * (p0[0] + p1[0]), 0.5 * (p0[1] + p1[1]), 0.5 * (p0[2] + p1[2])];

    let v2 = rot_z(q[0], rot_y(q[1] + q[2], [0.34, 0.0, 0.0]));
    let p2 = [p1[0] + v2[0], p1[1] + v2[1], p1[2] + v2[2]];
    let p_mid2 = [0.5 * (p1[0] + p2[0]), 0.5 * (p1[1] + p2[1]), 0.5 * (p1[2] + p2[2])];

    let v3 = rot_z(q[0], rot_y(q[1] + q[2] + q[3], [0.18, 0.0, 0.0]));
    let p3 = [p2[0] + v3[0], p2[1] + v3[1], p2[2] + v3[2]];

    let v4 = rot_z(q[0], rot_y(q[1] + q[2] + q[3] + q[5] * 0.5, [0.14, 0.05 * libm::sin(q[4]), 0.0]));
    let p4 = [p3[0] + v4[0], p3[1] + v4[1], p3[2] + v4[2]];

    [p_mid1, p1, p_mid2, p2, p3, [0.5 * (p3[0] + p4[0]), 0.5 * (p3[1] + p4[1]), 0.5 * (p3[2] + p4[2])], p4]
}

pub fn config_is_free(scene: &PlanningScene, q: &Config6D) -> bool {
    let pts = arm_link_points(q);
    let link_rad = 0.055;

    for pt in &pts {
        if pt[2] < 0.06 {
            return false;
        }
        for s in &scene.spheres {
            let dx = pt[0] - s.center[0];
            let dy = pt[1] - s.center[1];
            let dz = pt[2] - s.center[2];
            let r = s.radius + link_rad;
            if dx * dx + dy * dy + dz * dz <= r * r {
                return false;
            }
        }
        for b in &scene.boxes {
            let cx = pt[0].clamp(b.min[0], b.max[0]);
            let cy = pt[1].clamp(b.min[1], b.max[1]);
            let cz = pt[2].clamp(b.min[2], b.max[2]);
            let dx = pt[0] - cx;
            let dy = pt[1] - cy;
            let dz = pt[2] - cz;
            if dx * dx + dy * dy + dz * dz <= link_rad * link_rad {
                return false;
            }
        }
    }
    true
}

#[inline]
pub fn dist_6d(a: &Config6D, b: &Config6D) -> f64 {
    let va = SVector::<f64, 6>::from_column_slice(a);
    let vb = SVector::<f64, 6>::from_column_slice(b);
    (va - vb).norm()
}

pub fn edge_is_free(scene: &PlanningScene, a: &Config6D, b: &Config6D, checks: &mut u64) -> bool {
    *checks += 1;
    let d = dist_6d(a, b);
    let steps = ((d / 0.10) as usize).clamp(4, 24);
    // Recursive midpoint subdivision checks coarse-to-fine for early collision exit
    for k in 1..steps {
        let t = (k as f64) / (steps as f64);
        let mut q = [0.0; 6];
        for i in 0..6 {
            q[i] = a[i] + t * (b[i] - a[i]);
        }
        if !config_is_free(scene, &q) {
            return false;
        }
    }
    true
}

pub fn sample_free_configs(scene: &PlanningScene, n_samples: usize, seed: u64) -> Vec<Config6D> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut samples = Vec::with_capacity(n_samples);
    samples.push(scene.start); // index 0 = start
    samples.push(scene.goal);  // index 1 = goal

    let mut attempts = 0;
    while samples.len() < n_samples && attempts < n_samples * 30 {
        attempts += 1;
        let mut q = [0.0; 6];
        for d in 0..6 {
            let u = (rng.next_u64() >> 11) as f64 / 9007199254740992.0;
            q[d] = scene.q_min[d] + u * (scene.q_max[d] - scene.q_min[d]);
        }
        if config_is_free(scene, &q) {
            samples.push(q);
        }
    }
    samples
}
