use nalgebra::{linalg::QR, DMatrix};

pub struct HessenbergTriangular {
    pub h: DMatrix<f64>,
    pub t: DMatrix<f64>,
    pub q: DMatrix<f64>,
    pub z: DMatrix<f64>,
}

#[inline]
pub fn givens(a: f64, b: f64) -> (f64, f64) {
    if b == 0.0 {
        return (1.0, 0.0);
    }
    if a == 0.0 {
        return (0.0, if b >= 0.0 { 1.0 } else { -1.0 });
    }
    let aa = libm::fabs(a);
    let ab = libm::fabs(b);
    if ab > aa {
        let tau = a / b;
        let s = libm::copysign(1.0 / libm::sqrt(1.0 + tau * tau), b);
        (s * tau, s)
    } else {
        let tau = b / a;
        let c = libm::copysign(1.0 / libm::sqrt(1.0 + tau * tau), a);
        (c, c * tau)
    }
}

/// Applies G^T = [[c, s], [-s, c]] from the left to rows (r1, r2) starting at col `col_start`.
#[inline]
pub fn rot_rows(m: &mut DMatrix<f64>, r1: usize, r2: usize, col_start: usize, col_end: usize, c: f64, s: f64) {
    for j in col_start..col_end {
        let x = m[(r1, j)];
        let y = m[(r2, j)];
        m[(r1, j)] = c * x + s * y;
        m[(r2, j)] = -s * x + c * y;
    }
}

/// Applies G = [[c, -s], [s, c]] from the right to cols (c1, c2) for rows `0..row_end`.
#[inline]
pub fn rot_cols(m: &mut DMatrix<f64>, c1: usize, c2: usize, row_start: usize, row_end: usize, c: f64, s: f64) {
    for i in row_start..row_end {
        let x = m[(i, c1)];
        let y = m[(i, c2)];
        m[(i, c1)] = c * x + s * y;
        m[(i, c2)] = -s * x + c * y;
    }
}

/// Reduces pencil (A, B) to (H, T) = (Q^T A Z, Q^T B Z) with H upper Hessenberg and T upper triangular.
pub fn reduce_hessenberg_triangular(a: &DMatrix<f64>, b: &DMatrix<f64>) -> HessenbergTriangular {
    let m = a.nrows();
    // 1. Initial QR decomposition of B via nalgebra::linalg::QR
    let qr = QR::new(b.clone());
    let mut q = qr.q();
    let mut t = qr.r();
    let mut h = q.transpose() * a;
    let mut z = DMatrix::<f64>::identity(m, m);

    // Ensure strict lower triangle of T is clean
    for i in 1..m {
        for j in 0..i {
            t[(i, j)] = 0.0;
        }
    }

    // 2. Simultaneous Hessenberg-Triangular reduction via Givens rotations
    if m >= 3 {
        for j in 0..(m - 2) {
            for i in ((j + 2)..m).rev() {
                // Zero H[i, j] using H[i - 1, j] via left rotation on rows (i - 1, i)
                let (cl, sl) = givens(h[(i - 1, j)], h[(i, j)]);
                rot_rows(&mut h, i - 1, i, j, m, cl, sl);
                h[(i, j)] = 0.0;
                rot_rows(&mut t, i - 1, i, i - 1, m, cl, sl);
                rot_cols(&mut q, i - 1, i, 0, m, cl, sl);

                // Zero fill-in T[i, i - 1] using T[i, i] via right rotation on cols (i - 1, i)
                let (cr, sr) = givens(t[(i, i)], t[(i, i - 1)]);
                // Note: rot_cols computes new_c1 = c*x + s*y; to zero x = T[i, i-1] with y = T[i, i]:
                // we want cr*x - sr*y = 0 or pass (-sr, cr)
                let _ = (cr, sr);
                let (c2, s2) = givens(t[(i, i)], -t[(i, i - 1)]);
                // Wait: rot_cols sets col2' = -s2*x + c2*y and col1' = c2*x + s2*y.
                // Let's zero col1' (T[i, i-1]): need c2 * T[i, i-1] + s2 * T[i, i] = 0 -> (c, s) = (-T[i,i], T[i,i-1]) normalized.
                let (cz, sz) = givens(t[(i, i)], t[(i, i - 1)]);
                // With givens(a, b): c*a + s*b = r, -s*a + c*b = 0.
                // For col1' = -sz*y + cz*x? Wait: let's use explicit right rotation:
                // col1' = cz * col1 - sz * col2, col2' = sz * col1 + cz * col2?
                // Wait: if (cz, sz) = givens(T[i,i], T[i,i-1]), then cz*T[i,i] + sz*T[i,i-1] = r and -sz*T[i,i] + cz*T[i,i-1] = 0!
                // So col1' = cz*col1 - sz*col2 gives T'[i, i-1] = cz*T[i, i-1] - sz*T[i, i] = 0!
                let _ = (c2, s2);
                rot_cols_right_zero_first(&mut t, i - 1, i, 0, i + 1, cz, sz);
                t[(i, i - 1)] = 0.0;
                rot_cols_right_zero_first(&mut h, i - 1, i, 0, m, cz, sz);
                rot_cols_right_zero_first(&mut z, i - 1, i, 0, m, cz, sz);
            }
        }
    }

    HessenbergTriangular { h, t, q, z }
}

/// Applies G = [[c, s], [-s, c]] from the right to cols (c1, c2) so:
///   col1' = c * col1 - s * col2
///   col2' = s * col1 + c * col2
/// When (c, s) = givens(M[row, c2], M[row, c1]), M'[row, c1] = c*M[row,c1] - s*M[row,c2] = 0!
#[inline]
pub fn rot_cols_right_zero_first(
    m: &mut DMatrix<f64>,
    c1: usize,
    c2: usize,
    row_start: usize,
    row_end: usize,
    c: f64,
    s: f64,
) {
    for i in row_start..row_end {
        let x = m[(i, c1)];
        let y = m[(i, c2)];
        m[(i, c1)] = c * x - s * y;
        m[(i, c2)] = s * x + c * y;
    }
}
