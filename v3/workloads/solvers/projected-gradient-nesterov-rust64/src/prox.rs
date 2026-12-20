extern crate alloc;

use alloc::vec::Vec;
use libm::fabs;
use nalgebra::DVector;

#[derive(Clone, Copy)]
pub enum ProxOp {
    L1 { lambda: f64 },
    ElasticNet { lambda1: f64, lambda2: f64 },
    Simplex { radius: f64 },
    Box { lo: f64, hi: f64 },
}

impl ProxOp {
    pub fn apply_into(&self, v: &DVector<f64>, step: f64, out: &mut DVector<f64>) {
        match *self {
            ProxOp::L1 { lambda } => {
                let thresh = step * lambda;
                for (dst, &x) in out.iter_mut().zip(v.iter()) {
                    let ax = fabs(x);
                    *dst = if ax <= thresh {
                        0.0
                    } else if x > 0.0 {
                        x - thresh
                    } else {
                        x + thresh
                    };
                }
            }
            ProxOp::ElasticNet { lambda1, lambda2 } => {
                let thresh = step * lambda1;
                let denom = 1.0 + step * lambda2;
                for (dst, &x) in out.iter_mut().zip(v.iter()) {
                    let ax = fabs(x);
                    *dst = if ax <= thresh {
                        0.0
                    } else if x > 0.0 {
                        (x - thresh) / denom
                    } else {
                        (x + thresh) / denom
                    };
                }
            }
            ProxOp::Simplex { radius } => {
                let p = project_simplex(v, radius);
                out.copy_from(&p);
            }
            ProxOp::Box { lo, hi } => {
                for (dst, &x) in out.iter_mut().zip(v.iter()) {
                    *dst = x.clamp(lo, hi);
                }
            }
        }
    }

    pub fn nonsmooth_value(&self, x: &DVector<f64>) -> f64 {
        match *self {
            ProxOp::L1 { lambda } => lambda * x.iter().map(|&v| fabs(v)).sum::<f64>(),
            ProxOp::ElasticNet { lambda1, lambda2 } => {
                let l1: f64 = x.iter().map(|&v| fabs(v)).sum();
                let l2: f64 = x.dot(x);
                lambda1 * l1 + 0.5 * lambda2 * l2
            }
            ProxOp::Simplex { .. } | ProxOp::Box { .. } => 0.0,
        }
    }
}

/// Exact Euclidean projection onto the simplex {x >= 0 : sum(x) = radius}
/// via Duchi et al. (2008) O(n log n) algorithm.
pub fn project_simplex(v: &DVector<f64>, radius: f64) -> DVector<f64> {
    let n = v.len();
    let mut u: Vec<f64> = v.iter().copied().collect();
    u.sort_by(|a, b| b.total_cmp(a));

    let mut cssv = 0.0;
    let mut rho = 0usize;
    let mut theta = 0.0;
    for (j, &uj) in u.iter().enumerate() {
        cssv += uj;
        let t = (cssv - radius) / ((j + 1) as f64);
        if uj - t > 0.0 {
            rho = j + 1;
            theta = t;
        }
    }
    if rho == 0 {
        return DVector::from_element(n, radius / (n as f64));
    }
    v.map(|x| {
        let d = x - theta;
        if d > 0.0 { d } else { 0.0 }
    })
}
