use libm::sqrt;
use nalgebra::{DMatrix, DVector};

use crate::prox::ProxOp;

pub struct FistaResult {
    pub x: DVector<f64>,
    pub objective: f64,
    pub data_residual: f64,
    pub nnz: usize,
    pub iters: usize,
    pub restarts: usize,
}

#[inline]
fn eval_least_squares_into(
    a: &DMatrix<f64>,
    b: &DVector<f64>,
    x: &DVector<f64>,
    r: &mut DVector<f64>,
    g: Option<&mut DVector<f64>>,
) -> f64 {
    a.mul_to(x, r);
    *r -= b;
    let f = 0.5 * r.dot(r);
    if let Some(grad) = g {
        a.tr_mul_to(r, grad);
    }
    f
}

/// Nesterov FISTA with backtracking Lipschitz estimation and
/// O'Donoghue & Candès (2015) adaptive gradient restart momentum.
pub fn solve_fista(
    a: &DMatrix<f64>,
    b: &DVector<f64>,
    x0: &DVector<f64>,
    prox: ProxOp,
    max_iters: usize,
    tol: f64,
    adaptive_restart: bool,
) -> FistaResult {
    let rows = a.nrows();
    let n = x0.len();
    let mut x = x0.clone();
    let mut y = x0.clone();
    let mut x_next = DVector::zeros(n);
    let mut cand_in = DVector::zeros(n);
    let mut diff = DVector::zeros(n);
    let mut step_dx = DVector::zeros(n);
    let mut gy = DVector::zeros(n);
    let mut r_buf = DVector::zeros(rows);

    let mut t = 1.0_f64;
    let mut lipschitz = 1.0_f64;
    let eta = 1.5_f64;

    let mut iters = 0usize;
    let mut restarts = 0usize;

    for iter in 1..=max_iters {
        iters = iter;
        let fy = eval_least_squares_into(a, b, &y, &mut r_buf, Some(&mut gy));

        // Backtracking line search for local Lipschitz majorization
        let mut l_trial = if (iter & 3) == 0 {
            (lipschitz * 0.9).max(1e-6)
        } else {
            lipschitz.max(1e-6)
        };

        for _ in 0..32 {
            let step = 1.0 / l_trial;
            for i in 0..n {
                cand_in[i] = y[i] - gy[i] * step;
            }
            prox.apply_into(&cand_in, step, &mut x_next);
            for i in 0..n {
                diff[i] = x_next[i] - y[i];
            }

            let fx = eval_least_squares_into(a, b, &x_next, &mut r_buf, None);
            let q = fy + gy.dot(&diff) + 0.5 * l_trial * diff.dot(&diff);
            if fx <= q + 1e-12 {
                lipschitz = l_trial;
                break;
            }
            l_trial *= eta;
        }

        for i in 0..n {
            step_dx[i] = x_next[i] - x[i];
        }
        let dx_norm = sqrt(step_dx.dot(&step_dx));
        let x_norm = sqrt(x_next.dot(&x_next)).max(1.0);

        // Adaptive gradient restart: (y_k - x_{k+1}) . (x_{k+1} - x_k) > 0
        if adaptive_restart && (-diff.dot(&step_dx)) > 0.0 {
            t = 1.0;
            y.copy_from(&x_next);
            restarts += 1;
        } else {
            let t_next = 0.5 * (1.0 + sqrt(1.0 + 4.0 * t * t));
            let beta = (t - 1.0) / t_next;
            for i in 0..n {
                y[i] = x_next[i] + step_dx[i] * beta;
            }
            t = t_next;
        }

        x.copy_from(&x_next);
        if iter > 5 && dx_norm <= tol * x_norm {
            break;
        }
    }

    a.mul_to(&x, &mut r_buf);
    r_buf -= b;
    let res_norm = sqrt(r_buf.dot(&r_buf));
    let obj = 0.5 * r_buf.dot(&r_buf) + prox.nonsmooth_value(&x);
    let nnz = x.iter().filter(|&&v| libm::fabs(v) > 1e-6).count();

    FistaResult {
        x,
        objective: obj,
        data_residual: res_norm,
        nnz,
        iters,
        restarts,
    }
}
