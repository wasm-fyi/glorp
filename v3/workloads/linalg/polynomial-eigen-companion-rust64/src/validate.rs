use crate::qep::{CompanionPencil, QuadraticEigenProblem};
use crate::qz::QzResult;
use alloc::vec::Vec;
use nalgebra::DMatrix;
use num_complex::Complex64;

pub struct QepVerification {
    pub schur_err_a: f64,
    pub schur_err_b: f64,
    pub ortho_err_q: f64,
    pub ortho_err_z: f64,
    pub max_qep_residual: f64,
    pub finite_count: usize,
    pub infinite_count: usize,
    pub max_real_part: f64,
}

fn frob_diff(a: &DMatrix<f64>, b: &DMatrix<f64>) -> f64 {
    let mut s = 0.0;
    for (x, y) in a.iter().zip(b.iter()) {
        let d = x - y;
        s += d * d;
    }
    libm::sqrt(s)
}

fn ortho_defect(q: &DMatrix<f64>) -> f64 {
    let qtq = q.transpose() * q;
    let id = DMatrix::<f64>::identity(q.ncols(), q.ncols());
    frob_diff(&qtq, &id)
}

/// Computes complex eigenvector y of the generalized upper quasi-triangular pencil (H - mu*T) y = 0
/// via shifted inverse iteration (2 steps) on the companion Schur form, then recovers QEP eigenvector
/// and evaluates ||(lambda^2 M + lambda C + K) x|| / (|lambda|^2 ||M|| + |lambda| ||C|| + ||K||).
fn eval_qep_residual(
    qep: &QuadraticEigenProblem,
    pencil: &CompanionPencil,
    qz: &QzResult,
    mu: Complex64,
    m_norm: f64,
    c_norm: f64,
    k_norm: f64,
) -> f64 {
    let m = qz.h.nrows();
    let n = qep.n;
    // Build shifted matrix S = H - mu * T (complex) and run 2 steps of inverse iteration using LU
    let mut s_mat = DMatrix::<Complex64>::zeros(m, m);
    for i in 0..m {
        for j in 0..m {
            s_mat[(i, j)] = Complex64::new(qz.h[(i, j)], 0.0) - mu * Complex64::new(qz.t[(i, j)], 0.0);
        }
        // Small diagonal shift regularization so LU stays non-singular
        s_mat[(i, i)] += Complex64::new(1.0e-14, 1.0e-15);
    }

    let lu = s_mat.lu();
    let mut y = nalgebra::DVector::<Complex64>::from_fn(m, |i, _| {
        Complex64::new(1.0 / (1.0 + 0.1 * (i as f64)), 0.05 * ((i % 3) as f64))
    });
    for _ in 0..3 {
        if let Some(sol) = lu.solve(&y) {
            let nrm = libm::sqrt(sol.iter().map(|c| c.norm_sqr()).sum::<f64>());
            if nrm > 1.0e-30 {
                y = sol / Complex64::new(nrm, 0.0);
            }
        }
    }

    // Lift to companion eigenvector v = Z * y
    let mut v = alloc::vec![Complex64::new(0.0, 0.0); m];
    for i in 0..m {
        let mut sum = Complex64::new(0.0, 0.0);
        for j in 0..m {
            sum += Complex64::new(qz.z[(i, j)], 0.0) * y[j];
        }
        v[i] = sum;
    }

    // Select top or bottom half of v = [x; mu * x] depending on norm
    let top_n2: f64 = v[0..n].iter().map(|c| c.norm_sqr()).sum();
    let bot_n2: f64 = v[n..m].iter().map(|c| c.norm_sqr()).sum();
    let slice = if top_n2 >= bot_n2 { &v[0..n] } else { &v[n..m] };
    let x_norm = libm::sqrt(slice.iter().map(|c| c.norm_sqr()).sum::<f64>());
    if x_norm <= 1.0e-30 {
        return 1.0;
    }

    let lambda = mu * pencil.alpha_scale;
    let lambda2 = lambda * lambda;

    let mut res_n2 = 0.0;
    for i in 0..n {
        let mut row_val = Complex64::new(0.0, 0.0);
        for j in 0..n {
            let coeff = lambda2 * qep.m[(i, j)] + lambda * qep.c[(i, j)] + qep.k[(i, j)];
            row_val += coeff * (slice[j] / x_norm);
        }
        res_n2 += row_val.norm_sqr();
    }

    let lam_abs = lambda.norm();
    let denom = lam_abs * lam_abs * m_norm + lam_abs * c_norm + k_norm;
    if denom > 0.0 {
        libm::sqrt(res_n2) / denom
    } else {
        libm::sqrt(res_n2)
    }
}

pub fn verify_qep_qz(
    qep: &QuadraticEigenProblem,
    pencil: &CompanionPencil,
    qz: &QzResult,
    out_lambdas: &mut Vec<Complex64>,
) -> QepVerification {
    let a_rec = &qz.q * &qz.h * qz.z.transpose();
    let b_rec = &qz.q * &qz.t * qz.z.transpose();

    let a_norm = pencil.a.norm().max(1.0);
    let b_norm = pencil.b.norm().max(1.0);
    let schur_err_a = frob_diff(&a_rec, &pencil.a) / a_norm;
    let schur_err_b = frob_diff(&b_rec, &pencil.b) / b_norm;
    let ortho_err_q = ortho_defect(&qz.q);
    let ortho_err_z = ortho_defect(&qz.z);

    let m_norm = qep.m.norm();
    let c_norm = qep.c.norm();
    let k_norm = qep.k.norm();

    let mut max_qep_residual = 0.0;
    let mut finite_count = 0usize;
    let mut infinite_count = 0usize;
    let mut max_real_part = -1.0e300;

    out_lambdas.clear();
    for ev in &qz.eigenvalues {
        if ev.is_infinite || libm::fabs(ev.beta) <= 1.0e-14 {
            infinite_count += 1;
            continue;
        }
        let mu = ev.alpha / ev.beta;
        let lambda = mu * pencil.alpha_scale;
        out_lambdas.push(lambda);
        finite_count += 1;
        if lambda.re > max_real_part {
            max_real_part = lambda.re;
        }
        let res = eval_qep_residual(qep, pencil, qz, mu, m_norm, c_norm, k_norm);
        if res > max_qep_residual {
            max_qep_residual = res;
        }
    }

    QepVerification {
        schur_err_a,
        schur_err_b,
        ortho_err_q,
        ortho_err_z,
        max_qep_residual,
        finite_count,
        infinite_count,
        max_real_part,
    }
}
