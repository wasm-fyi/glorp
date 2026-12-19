use nalgebra::DVector;

pub struct BoxObstacle {
    pub min_b: DVector<f64>,
    pub max_b: DVector<f64>,
}

pub struct SphereObstacle {
    pub center: DVector<f64>,
    pub radius: f64,
}

pub struct Scene {
    pub dim: usize,
    pub lo: Vec<f64>,
    pub hi: Vec<f64>,
    pub start: DVector<f64>,
    pub goal: DVector<f64>,
    pub boxes: Vec<BoxObstacle>,
    pub spheres: Vec<SphereObstacle>,
}

impl Scene {
    pub fn is_state_free(&self, q: &DVector<f64>) -> bool {
        for i in 0..self.dim {
            if q[i] < self.lo[i] || q[i] > self.hi[i] {
                return false;
            }
        }
        for b in &self.boxes {
            let mut inside = true;
            for i in 0..self.dim {
                if q[i] < b.min_b[i] || q[i] > b.max_b[i] {
                    inside = false;
                    break;
                }
            }
            if inside {
                return false;
            }
        }
        for s in &self.spheres {
            let mut d2 = 0.0;
            for i in 0..self.dim {
                let d = q[i] - s.center[i];
                d2 += d * d;
            }
            if d2 <= s.radius * s.radius {
                return false;
            }
        }
        true
    }

    pub fn is_segment_free(&self, a: &DVector<f64>, b: &DVector<f64>, step: f64) -> bool {
        let diff = b - a;
        let dist = diff.norm();
        let n_steps = (libm::ceil(dist / step) as usize).max(2);
        for k in 0..=n_steps {
            let t = (k as f64) / (n_steps as f64);
            let q = a + &diff * t;
            if !self.is_state_free(&q) {
                return false;
            }
        }
        true
    }
}

/// 6-DOF narrow-passage configuration-space scene
pub fn build_6d_narrow_passage() -> Scene {
    let dim = 6;
    let lo = vec![-2.5; dim];
    let hi = vec![2.5; dim];
    let start = DVector::from_vec(vec![-1.8, -0.8, 0.3, -0.4, 0.2, -0.3]);
    let goal = DVector::from_vec(vec![1.8, 0.9, -0.3, 0.5, -0.2, 0.4]);

    // Central wall across x in [-0.25, 0.25] with two narrow apertures
    let boxes = vec![
        BoxObstacle {
            min_b: DVector::from_vec(vec![-0.25, -2.5, -2.5, -2.5, -2.5, -2.5]),
            max_b: DVector::from_vec(vec![0.25, -0.35, 2.5, 2.5, 2.5, 2.5]),
        },
        BoxObstacle {
            min_b: DVector::from_vec(vec![-0.25, 0.45, -2.5, -2.5, -2.5, -2.5]),
            max_b: DVector::from_vec(vec![0.25, 2.5, 2.5, 2.5, 2.5, 2.5]),
        },
    ];
    let spheres = vec![
        SphereObstacle {
            center: DVector::from_vec(vec![0.9, 0.1, 0.0, 0.1, 0.0, 0.0]),
            radius: 0.55,
        },
        SphereObstacle {
            center: DVector::from_vec(vec![-0.9, 0.0, 0.1, -0.1, 0.0, 0.1]),
            radius: 0.50,
        },
    ];

    Scene { dim, lo, hi, start, goal, boxes, spheres }
}

/// 4-DOF bugtrap & multi-pillar obstacle scene
pub fn build_4d_bugtrap() -> Scene {
    let dim = 4;
    let lo = vec![-3.0; dim];
    let hi = vec![3.0; dim];
    let start = DVector::from_vec(vec![-2.0, 0.0, 0.0, 0.0]);
    let goal = DVector::from_vec(vec![2.1, 0.2, 0.3, -0.2]);

    let boxes = vec![
        BoxObstacle {
            min_b: DVector::from_vec(vec![-0.3, -1.6, -3.0, -3.0]),
            max_b: DVector::from_vec(vec![0.1, -0.45, 3.0, 3.0]),
        },
        BoxObstacle {
            min_b: DVector::from_vec(vec![-0.3, 0.45, -3.0, -3.0]),
            max_b: DVector::from_vec(vec![0.1, 1.6, 3.0, 3.0]),
        },
    ];
    let spheres = vec![
        SphereObstacle {
            center: DVector::from_vec(vec![1.0, -0.35, 0.1, 0.0]),
            radius: 0.65,
        },
        SphereObstacle {
            center: DVector::from_vec(vec![1.05, 0.75, -0.1, 0.1]),
            radius: 0.55,
        },
    ];

    Scene { dim, lo, hi, start, goal, boxes, spheres }
}
