// Two-sided cyclic Jacobi (Kogbetliantz) 3x3 SVD in f64:
// Decomposes H = U * diag(sigma) * V^T with sigma[0] >= sigma[1] >= sigma[2] >= 0
// and orthogonal 3x3 matrices U, V.

pub struct Svd3 {
    pub u: [[f64; 3]; 3],
    pub s: [f64; 3],
    pub v: [[f64; 3]; 3],
}

#[inline]
fn rot_2x2_svd(app: f64, apq: f64, aqp: f64, aqq: f64) -> (f64, f64, f64, f64) {
    // 1. Symmetrize M = [[app, apq], [aqp, aqq]] via left rotation G(alpha)^T * M:
    //    (0,1) = ca*apq + sa*aqq, (1,0) = -sa*app + ca*aqp => equal when (aqp - apq)*ca = (app + aqq)*sa
    let diff = aqp - apq;
    let sum = app + aqq;
    let (ca, sa) = if libm::fabs(diff) <= 1e-16 && libm::fabs(sum) <= 1e-16 {
        (1.0, 0.0)
    } else {
        let r = libm::hypot(sum, diff);
        (sum / r, diff / r)
    };

    let s00 = ca * app + sa * aqp;
    let s01 = ca * apq + sa * aqq;
    let s11 = -sa * apq + ca * aqq;

    // 2. Diagonalize symmetric [[s00, s01], [s01, s11]] with R(psi)^T S R(psi)
    let (cp, sp) = if libm::fabs(s01) <= 1e-16 {
        (1.0, 0.0)
    } else {
        let tau = (s00 - s11) / (2.0 * s01);
        let t = if tau >= 0.0 {
            1.0 / (tau + libm::sqrt(1.0 + tau * tau))
        } else {
            -1.0 / (-tau + libm::sqrt(1.0 + tau * tau))
        };
        let c = 1.0 / libm::sqrt(1.0 + t * t);
        (c, t * c)
    };

    // Total left rotation U_2 = G(alpha) * R(psi)
    let cu = ca * cp - sa * sp;
    let su = sa * cp + ca * sp;
    (cu, su, cp, sp)
}

pub fn jacobi_svd3(h: [[f64; 3]; 3]) -> Svd3 {
    let mut a = h;
    let mut u = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];
    let mut v = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]];

    const PAIRS: [(usize, usize); 3] = [(0, 1), (0, 2), (1, 2)];

    for _sweep in 0..16 {
        let mut off_norm2 = 0.0;
        for i in 0..3 {
            for j in 0..3 {
                if i != j {
                    off_norm2 += a[i][j] * a[i][j];
                }
            }
        }
        if off_norm2 < 1e-28 {
            break;
        }

        for &(p, q) in &PAIRS {
            let (cu, su, cv, sv) = rot_2x2_svd(a[p][p], a[p][q], a[q][p], a[q][q]);

            // Left multiply: A <- U_2^T * A (modifies rows p, q)
            for col in 0..3 {
                let ap = a[p][col];
                let aq = a[q][col];
                a[p][col] = cu * ap + su * aq;
                a[q][col] = -su * ap + cu * aq;
            }
            // Right multiply: A <- A * V_2 (modifies cols p, q)
            for row in 0..3 {
                let ap = a[row][p];
                let aq = a[row][q];
                a[row][p] = cv * ap + sv * aq;
                a[row][q] = -sv * ap + cv * aq;
            }
            // Accumulate U <- U * U_2 (modifies cols p, q)
            for row in 0..3 {
                let up = u[row][p];
                let uq = u[row][q];
                u[row][p] = cu * up + su * uq;
                u[row][q] = -su * up + cu * uq;
            }
            // Accumulate V <- V * V_2 (modifies cols p, q)
            for row in 0..3 {
                let vp = v[row][p];
                let vq = v[row][q];
                v[row][p] = cv * vp + sv * vq;
                v[row][q] = -sv * vp + cv * vq;
            }
        }
    }

    let mut s = [a[0][0], a[1][1], a[2][2]];
    for i in 0..3 {
        if s[i] < 0.0 {
            s[i] = -s[i];
            for r in 0..3 {
                u[r][i] = -u[r][i];
            }
        }
    }

    // Sort singular values descending
    for i in 0..2 {
        let mut best = i;
        for j in (i + 1)..3 {
            if s[j] > s[best] {
                best = j;
            }
        }
        if best != i {
            s.swap(i, best);
            for r in 0..3 {
                let tu = u[r][i];
                u[r][i] = u[r][best];
                u[r][best] = tu;
                let tv = v[r][i];
                v[r][i] = v[r][best];
                v[r][best] = tv;
            }
        }
    }

    Svd3 { u, s, v }
}

pub fn det3(m: &[[f64; 3]; 3]) -> f64 {
    m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1])
        - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
        + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
}
