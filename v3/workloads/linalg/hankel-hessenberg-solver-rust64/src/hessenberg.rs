use alloc::vec;
use alloc::vec::Vec;
use libm::{fabs, hypot, sqrt};

#[inline]
fn givens_pair(a: f64, b: f64) -> (f64, f64, f64) {
    if b == 0.0 {
        return (1.0, 0.0, a);
    }
    if a == 0.0 {
        let s = if b >= 0.0 { 1.0 } else { -1.0 };
        return (0.0, s, fabs(b));
    }
    let r = hypot(a, b);
    (a / r, b / r, r)
}

/// Solves square upper Hessenberg linear system H * x = b in O(n^2) time
/// via sequential Givens rotations and back-substitution.
/// `h` is row-major n x n with H[i, j] == 0 for i > j + 1.
pub fn solve_hessenberg_givens(n: usize, h_in: &[f64], rhs_in: &[f64]) -> Option<Vec<f64>> {
    if h_in.len() != n * n || rhs_in.len() != n || n == 0 {
        return None;
    }
    let mut h = h_in.to_vec();
    let mut b = rhs_in.to_vec();

    for k in 0..(n - 1) {
        let a = h[k * n + k];
        let sub = h[(k + 1) * n + k];
        let (c, s, r) = givens_pair(a, sub);
        if fabs(r) < 1e-30 {
            return None;
        }
        h[k * n + k] = r;
        h[(k + 1) * n + k] = 0.0;

        for j in (k + 1)..n {
            let hk = h[k * n + j];
            let hk1 = h[(k + 1) * n + j];
            h[k * n + j] = c * hk + s * hk1;
            h[(k + 1) * n + j] = -s * hk + c * hk1;
        }

        let bk = b[k];
        let bk1 = b[k + 1];
        b[k] = c * bk + s * bk1;
        b[k + 1] = -s * bk + c * bk1;
    }

    if fabs(h[(n - 1) * n + (n - 1)]) < 1e-30 {
        return None;
    }

    let mut x = vec![0.0; n];
    for i in (0..n).rev() {
        let mut sum = b[i];
        for j in (i + 1)..n {
            sum -= h[i * n + j] * x[j];
        }
        x[i] = sum / h[i * n + i];
    }
    Some(x)
}

/// Solves rectangular (m + 1) x m Arnoldi/GMRES least-squares problem:
/// min_y || beta * e_1 - H_bar * y ||_2 via sequential Givens rotations.
/// Returns (y, residual_norm).
pub fn solve_arnoldi_ls(m: usize, h_bar_in: &[f64], beta: f64) -> Option<(Vec<f64>, f64)> {
    if h_bar_in.len() != (m + 1) * m || m == 0 {
        return None;
    }
    let mut h = h_bar_in.to_vec();
    let mut g = vec![0.0; m + 1];
    g[0] = beta;

    for k in 0..m {
        let a = h[k * m + k];
        let sub = h[(k + 1) * m + k];
        let (c, s, r) = givens_pair(a, sub);
        if fabs(r) < 1e-30 {
            return None;
        }
        h[k * m + k] = r;
        h[(k + 1) * m + k] = 0.0;

        for j in (k + 1)..m {
            let hk = h[k * m + j];
            let hk1 = h[(k + 1) * m + j];
            h[k * m + j] = c * hk + s * hk1;
            h[(k + 1) * m + j] = -s * hk + c * hk1;
        }

        let gk = g[k];
        let gk1 = g[k + 1];
        g[k] = c * gk + s * gk1;
        g[k + 1] = -s * gk + c * gk1;
    }

    let mut y = vec![0.0; m];
    for i in (0..m).rev() {
        let mut sum = g[i];
        for j in (i + 1)..m {
            sum -= h[i * m + j] * y[j];
        }
        y[i] = sum / h[i * m + i];
    }
    Some((y, fabs(g[m])))
}

pub fn relative_residual(n: usize, h: &[f64], x: &[f64], b: &[f64]) -> f64 {
    let mut res2 = 0.0;
    let mut b2 = 0.0;
    for i in 0..n {
        let mut ax = 0.0;
        let j_start = if i > 0 { i - 1 } else { 0 };
        for j in j_start..n {
            ax += h[i * n + j] * x[j];
        }
        let d = ax - b[i];
        res2 += d * d;
        b2 += b[i] * b[i];
    }
    if b2 == 0.0 {
        sqrt(res2)
    } else {
        sqrt(res2 / b2)
    }
}
