use nalgebra::{Matrix3, Vector3};

/// Exact deterministic 3x3 symmetric Jacobi eigendecomposition:
/// Computes A = V * diag(evals) * V^T for symmetric 3x3 matrix `a`.
pub fn sym_eigen_3x3(a: &Matrix3<f64>) -> (Vector3<f64>, Matrix3<f64>) {
    let mut m = *a;
    let mut v = Matrix3::<f64>::identity();

    for _sweep in 0..16 {
        // Find largest off-diagonal element
        let a01 = libm::fabs(m[(0, 1)]);
        let a02 = libm::fabs(m[(0, 2)]);
        let a12 = libm::fabs(m[(1, 2)]);

        let (p, q) = if a01 >= a02 && a01 >= a12 {
            (0, 1)
        } else if a02 >= a12 {
            (0, 2)
        } else {
            (1, 2)
        };

        let mpq = m[(p, q)];
        if libm::fabs(mpq) < 1e-14 {
            break;
        }

        let mpp = m[(p, p)];
        let mqq = m[(q, q)];
        let tau = (mqq - mpp) / (2.0 * mpq);
        let t = if tau >= 0.0 {
            1.0 / (tau + libm::sqrt(1.0 + tau * tau))
        } else {
            -1.0 / (-tau + libm::sqrt(1.0 + tau * tau))
        };
        let c = 1.0 / libm::sqrt(1.0 + t * t);
        let s = t * c;

        m[(p, p)] = mpp - t * mpq;
        m[(q, q)] = mqq + t * mpq;
        m[(p, q)] = 0.0;
        m[(q, p)] = 0.0;

        let r = 3 - p - q;
        let mrp = m[(r, p)];
        let mrq = m[(r, q)];
        m[(r, p)] = c * mrp - s * mrq;
        m[(p, r)] = m[(r, p)];
        m[(r, q)] = s * mrp + c * mrq;
        m[(q, r)] = m[(r, q)];

        for row in 0..3 {
            let vp = v[(row, p)];
            let vq = v[(row, q)];
            v[(row, p)] = c * vp - s * vq;
            v[(row, q)] = s * vp + c * vq;
        }
    }

    (Vector3::new(m[(0, 0)], m[(1, 1)], m[(2, 2)]), v)
}
