use alloc::vec;
use alloc::vec::Vec;
use libm::{exp, fabs, log};

use crate::csr::{splitmix64, CsrMatrix};

#[derive(Clone, Copy)]
pub enum SvmLoss {
    L1,
    L2,
}

pub struct SvmSolution {
    pub w: Vec<f64>,
    pub alpha: Vec<f64>,
    pub primal_obj: f64,
    pub dual_obj: f64,
    pub iterations: usize,
}

/// Hsieh et al. (2008) Dual Coordinate Descent with active-set shrinking
/// for L1-loss and L2-loss Linear SVM (LIBLINEAR algorithm).
pub fn solve_linear_svm_dcd(
    x: &CsrMatrix,
    y: &[i8],
    loss: SvmLoss,
    c_reg: f64,
    eps: f64,
    max_iter: usize,
    seed: u64,
) -> SvmSolution {
    let l = x.num_rows;
    let n = x.num_cols;
    let mut alpha = vec![0.0f64; l];
    let mut w = vec![0.0f64; n];
    let mut qd = vec![0.0f64; l];
    let mut index: Vec<usize> = (0..l).collect();

    let (upper_bound, diag_val) = match loss {
        SvmLoss::L1 => (c_reg, 0.0),
        SvmLoss::L2 => (f64::INFINITY, 0.5 / c_reg),
    };

    for i in 0..l {
        qd[i] = diag_val + x.row_norm_sq(i);
    }

    let mut active_size = l;
    let mut pgmax_old = f64::INFINITY;
    let mut pgmin_old = f64::NEG_INFINITY;
    let mut rng = seed;
    let mut iter = 0usize;

    while iter < max_iter {
        let mut pgmax_new = f64::NEG_INFINITY;
        let mut pgmin_new = f64::INFINITY;

        // Permute active indices
        for i in 0..active_size {
            let j = i + ((splitmix64(&mut rng) as usize) % (active_size - i));
            index.swap(i, j);
        }

        let mut s = 0usize;
        while s < active_size {
            let i = index[s];
            let yi = y[i] as f64;
            let g = yi * x.row_dot_dense(i, &w) - 1.0 + diag_val * alpha[i];

            let mut pg = 0.0;
            if alpha[i] == 0.0 {
                if g > pgmax_old {
                    active_size -= 1;
                    index.swap(s, active_size);
                    continue;
                } else if g < 0.0 {
                    pg = g;
                }
            } else if alpha[i] == upper_bound {
                if g < pgmin_old {
                    active_size -= 1;
                    index.swap(s, active_size);
                    continue;
                } else if g > 0.0 {
                    pg = g;
                }
            } else {
                pg = g;
            }

            if pg > pgmax_new {
                pgmax_new = pg;
            }
            if pg < pgmin_new {
                pgmin_new = pg;
            }

            if fabs(pg) > 1.0e-12 {
                let alpha_old = alpha[i];
                let mut new_a = alpha_old - g / qd[i];
                if new_a < 0.0 {
                    new_a = 0.0;
                } else if new_a > upper_bound {
                    new_a = upper_bound;
                }
                alpha[i] = new_a;
                let d = (new_a - alpha_old) * yi;
                if d != 0.0 {
                    x.row_axpy_dense(i, d, &mut w);
                }
            }

            s += 1;
        }

        iter += 1;
        if pgmax_new - pgmin_new <= eps {
            if active_size == l {
                break;
            }
            // Unshrink to verify full KKT optimality
            active_size = l;
            pgmax_old = f64::INFINITY;
            pgmin_old = f64::NEG_INFINITY;
            continue;
        }

        pgmax_old = if pgmax_new <= 0.0 { f64::INFINITY } else { pgmax_new };
        pgmin_old = if pgmin_new >= 0.0 { f64::NEG_INFINITY } else { pgmin_new };
    }

    let mut w_norm_sq = 0.0;
    for &wi in &w {
        w_norm_sq += wi * wi;
    }

    let mut hinge_sum = 0.0;
    let mut dual_quad = 0.0;
    let mut alpha_sum = 0.0;
    for i in 0..l {
        let margin = (y[i] as f64) * x.row_dot_dense(i, &w);
        let viol = (1.0 - margin).max(0.0);
        match loss {
            SvmLoss::L1 => hinge_sum += viol,
            SvmLoss::L2 => hinge_sum += viol * viol,
        }
        dual_quad += diag_val * alpha[i] * alpha[i];
        alpha_sum += alpha[i];
    }

    let primal_obj = 0.5 * w_norm_sq + c_reg * hinge_sum;
    let dual_obj = alpha_sum - 0.5 * (w_norm_sq + dual_quad);

    SvmSolution {
        w,
        alpha,
        primal_obj,
        dual_obj,
        iterations: iter,
    }
}

/// Yu, Huang & Lin (2011) Dual Coordinate Descent for L2-regularized Logistic Regression:
///   min_w  0.5 * ||w||^2 + C * sum_i log(1 + exp(-y_i * w^T x_i))
pub fn solve_l2_logistic_dcd(
    x: &CsrMatrix,
    y: &[i8],
    c_reg: f64,
    eps: f64,
    max_iter: usize,
    seed: u64,
) -> SvmSolution {
    let l = x.num_rows;
    let n = x.num_cols;
    // Dual variables: alpha[i] in (0, C), alpha_bar[i] = C - alpha[i]
    let mut alpha = vec![0.5 * c_reg; l];
    let mut w = vec![0.0f64; n];
    let mut x_norm_sq = vec![0.0f64; l];
    let mut index: Vec<usize> = (0..l).collect();

    // Initialize w = sum_i y_i * alpha_i * x_i
    for i in 0..l {
        x_norm_sq[i] = x.row_norm_sq(i);
        x.row_axpy_dense(i, (y[i] as f64) * alpha[i], &mut w);
    }

    let mut rng = seed;
    let mut iter = 0usize;

    while iter < max_iter {
        for i in 0..l {
            let j = i + ((splitmix64(&mut rng) as usize) % (l - i));
            index.swap(i, j);
        }

        let mut gnorm1_max = 0.0f64;
        for &i in &index {
            let yi = y[i] as f64;
            let xsq = x_norm_sq[i];
            let ywtx = yi * x.row_dot_dense(i, &w);
            let mut a = alpha[i];
            let mut b = c_reg - a;

            // Clamp away from exact endpoints for numerical log safety
            let eps_bnd = 1e-12 * c_reg;
            if a < eps_bnd {
                a = eps_bnd;
                b = c_reg - a;
            } else if b < eps_bnd {
                b = eps_bnd;
                a = c_reg - b;
            }

            // Inner Newton steps for 1D dual subproblem
            let g0 = ywtx + log(a / b);
            if fabs(g0) > gnorm1_max {
                gnorm1_max = fabs(g0);
            }

            let mut z = 0.0;
            for _newton in 0..8 {
                let az = (a + z).max(1e-15);
                let bz = (b - z).max(1e-15);
                let gp = ywtx + xsq * z + log(az / bz);
                if fabs(gp) <= 1e-12 {
                    break;
                }
                let gpp = xsq + 1.0 / az + 1.0 / bz;
                let mut dz = -gp / gpp;
                // Maintain a + z > 0 and b - z > 0 via fraction-to-boundary rule
                if a + z + dz <= 0.0 {
                    dz = -0.95 * (a + z);
                } else if b - z - dz <= 0.0 {
                    dz = 0.95 * (b - z);
                }
                z += dz;
            }

            let new_a = (a + z).clamp(1e-15, c_reg - 1e-15);
            let delta = new_a - alpha[i];
            if fabs(delta) > 1e-15 {
                alpha[i] = new_a;
                x.row_axpy_dense(i, delta * yi, &mut w);
            }
        }

        iter += 1;
        if gnorm1_max <= eps {
            break;
        }
    }

    let mut w_norm_sq = 0.0;
    for &wi in &w {
        w_norm_sq += wi * wi;
    }

    let mut log_loss = 0.0;
    let mut dual_ent = 0.0;
    for i in 0..l {
        let margin = (y[i] as f64) * x.row_dot_dense(i, &w);
        if margin >= 0.0 {
            log_loss += log(1.0 + exp(-margin));
        } else {
            log_loss += -margin + log(1.0 + exp(margin));
        }
        let a = alpha[i];
        let b = c_reg - a;
        if a > 0.0 {
            dual_ent += a * log(a);
        }
        if b > 0.0 {
            dual_ent += b * log(b);
        }
    }

    let primal_obj = 0.5 * w_norm_sq + c_reg * log_loss;
    let dual_obj = -(0.5 * w_norm_sq + dual_ent - c_reg * (l as f64) * log(c_reg));

    SvmSolution {
        w,
        alpha,
        primal_obj,
        dual_obj,
        iterations: iter,
    }
}

pub fn eval_accuracy(x: &CsrMatrix, y: &[i8], w: &[f64]) -> (usize, usize) {
    let mut correct = 0usize;
    for i in 0..x.num_rows {
        let score = x.row_dot_dense(i, w);
        let pred: i8 = if score >= 0.0 { 1 } else { -1 };
        if pred == y[i] {
            correct += 1;
        }
    }
    (correct, x.num_rows)
}
