use crate::hessenberg_tri::{givens, rot_cols, rot_cols_right_zero_first, rot_rows, HessenbergTriangular};
use nalgebra::DMatrix;
use num_complex::Complex64;

#[derive(Clone, Copy)]
pub struct GenEigenvalue {
    pub alpha: Complex64,
    pub beta: f64,
    pub is_infinite: bool,
}

pub struct QzResult {
    pub h: DMatrix<f64>,
    pub t: DMatrix<f64>,
    pub q: DMatrix<f64>,
    pub z: DMatrix<f64>,
    pub eigenvalues: alloc::vec::Vec<GenEigenvalue>,
    pub total_iters: usize,
}

fn mat_frob_norm(m: &DMatrix<f64>) -> f64 {
    let mut s = 0.0;
    for v in m.iter() {
        s += v * v;
    }
    libm::sqrt(s)
}

/// Deflates an isolated zero on T[k, k] inside active block [l..=r] to the bottom `r` and decouples `r`.
fn deflate_zero_t(
    h: &mut DMatrix<f64>,
    t: &mut DMatrix<f64>,
    q: &mut DMatrix<f64>,
    z: &mut DMatrix<f64>,
    l: usize,
    r: usize,
    k: usize,
) {
    let m = h.nrows();
    t[(k, k)] = 0.0;
    for j in k..r {
        // Left Givens on rows (j, j+1) to zero T[j+1, j+1] using T[j, j+1]
        let (cl, sl) = givens(t[(j, j + 1)], t[(j + 1, j + 1)]);
        rot_rows(t, j, j + 1, j, m, cl, sl);
        t[(j + 1, j + 1)] = 0.0;
        let col_start = if j > l { j - 1 } else { l };
        rot_rows(h, j, j + 1, col_start, m, cl, sl);
        rot_cols(q, j, j + 1, 0, m, cl, sl);

        // If j > l, left rotation introduced fill-in H[j+1, j-1]; zero it with right Givens on cols (j-1, j).
        // Because T[j, j-1] == 0 and T[j, j] == 0, rotating cols (j-1, j) preserves T's upper triangularity!
        if j > l {
            let (cz, sz) = givens(h[(j + 1, j)], h[(j + 1, j - 1)]);
            rot_cols_right_zero_first(h, j - 1, j, 0, j + 2, cz, sz);
            h[(j + 1, j - 1)] = 0.0;
            rot_cols_right_zero_first(t, j - 1, j, 0, j + 1, cz, sz);
            rot_cols_right_zero_first(z, j - 1, j, 0, m, cz, sz);
        }
    }
    // Now T[r, r] == 0 and T[r, r-1] == 0; zero H[r, r-1] via right Givens on cols (r-1, r)
    if r > l {
        let (cz, sz) = givens(h[(r, r)], h[(r, r - 1)]);
        rot_cols_right_zero_first(h, r - 1, r, 0, r + 1, cz, sz);
        h[(r, r - 1)] = 0.0;
        rot_cols_right_zero_first(t, r - 1, r, 0, r + 1, cz, sz);
        rot_cols_right_zero_first(z, r - 1, r, 0, m, cz, sz);
    }
}

/// Single-shift QZ step on 2x2 block [l, l+1] to split real eigenvalues if discriminant >= 0.
fn qz_step_2x2(
    h: &mut DMatrix<f64>,
    t: &mut DMatrix<f64>,
    q: &mut DMatrix<f64>,
    z: &mut DMatrix<f64>,
    l: usize,
) -> bool {
    let m = h.nrows();
    let r = l + 1;
    let b11 = t[(l, l)];
    let b12 = t[(l, r)];
    let b22 = t[(r, r)];
    if b11 == 0.0 || b22 == 0.0 {
        return false;
    }

    let a11 = h[(l, l)];
    let a12 = h[(l, r)];
    let a21 = h[(r, l)];
    let a22 = h[(r, r)];

    let m11 = a11 / b11;
    let m12 = (a12 - m11 * b12) / b22;
    let m21 = a21 / b11;
    let m22 = (a22 - m21 * b12) / b22;

    let half_tr = 0.5 * (m11 + m22);
    let diff = 0.5 * (m11 - m22);
    let disc = diff * diff + m12 * m21;
    if disc < 0.0 {
        // Complex conjugate pair: already in generalized real Schur form!
        return false;
    }

    let sq = libm::sqrt(disc);
    let mu = if libm::fabs(half_tr + sq - m22) < libm::fabs(half_tr - sq - m22) {
        half_tr + sq
    } else {
        half_tr - sq
    };

    // Shift vector (H - mu * T) * e_1
    let p0 = a11 - mu * b11;
    let p1 = a21;
    let (cl, sl) = givens(p0, p1);
    rot_rows(h, l, r, l, m, cl, sl);
    rot_rows(t, l, r, l, m, cl, sl);
    rot_cols(q, l, r, 0, m, cl, sl);

    let (cz, sz) = givens(t[(r, r)], t[(r, l)]);
    rot_cols_right_zero_first(t, l, r, 0, r + 1, cz, sz);
    t[(r, l)] = 0.0;
    rot_cols_right_zero_first(h, l, r, 0, r + 1, cz, sz);
    rot_cols_right_zero_first(z, l, r, 0, m, cz, sz);
    true
}

/// Francis-Wilkinson implicit double-shift QZ step on active block [l..=r] with r - l >= 2.
fn qz_double_shift_step(
    h: &mut DMatrix<f64>,
    t: &mut DMatrix<f64>,
    q: &mut DMatrix<f64>,
    z: &mut DMatrix<f64>,
    l: usize,
    r: usize,
    iter: usize,
) {
    let m = h.nrows();

    // 1. Compute trace & determinant of trailing 2x2 pencil H_22 * T_22^{-1}
    let (tr, det) = if iter % 15 == 14 {
        // Exceptional ad-hoc shift to break symmetry
        let s1 = (libm::fabs(h[(r, r - 1)]) + libm::fabs(h[(r - 1, r - 2)])) / t[(r, r)];
        let s2 = (libm::fabs(h[(r, r)]) / t[(r, r)]) + s1;
        (s1 + s2, s1 * s2)
    } else {
        let b11 = t[(r - 1, r - 1)];
        let b12 = t[(r - 1, r)];
        let b22 = t[(r, r)];
        let a11 = h[(r - 1, r - 1)];
        let a12 = h[(r - 1, r)];
        let a21 = h[(r, r - 1)];
        let a22 = h[(r, r)];

        let m11 = a11 / b11;
        let m12 = (a12 - m11 * b12) / b22;
        let m21 = a21 / b11;
        let m22 = (a22 - m21 * b12) / b22;
        (m11 + m22, m11 * m22 - m12 * m21)
    };

    // 2. First column of ((H T^{-1})^2 - tr * (H T^{-1}) + det * I) e_1
    let t00 = t[(l, l)];
    let t01 = t[(l, l + 1)];
    let t11 = t[(l + 1, l + 1)];

    let u0 = h[(l, l)] / t00;
    let u1 = h[(l + 1, l)] / t00;
    let w1 = u1 / t11;
    let w0 = (u0 - t01 * w1) / t00;

    let mut p0 = h[(l, l)] * w0 + h[(l, l + 1)] * w1 - tr * u0 + det;
    let mut p1 = h[(l + 1, l)] * w0 + h[(l + 1, l + 1)] * w1 - tr * u1;
    let p2 = h[(l + 2, l + 1)] * w1;

    // 3. Apply left Givens cascade on rows (l+1, l+2) and (l, l+1) to zero p2 and p1
    let (cl1, sl1) = givens(p1, p2);
    p1 = cl1 * p1 + sl1 * p2;
    rot_rows(h, l + 1, l + 2, l, m, cl1, sl1);
    rot_rows(t, l + 1, l + 2, l, m, cl1, sl1);
    rot_cols(q, l + 1, l + 2, 0, m, cl1, sl1);

    let (cl0, sl0) = givens(p0, p1);
    let _ = &mut p0;
    rot_rows(h, l, l + 1, l, m, cl0, sl0);
    rot_rows(t, l, l + 1, l, m, cl0, sl0);
    rot_cols(q, l, l + 1, 0, m, cl0, sl0);

    // 4. Restore upper triangularity of T in cols (l, l+1, l+2) via right rotations
    let row_lim = (l + 4).min(r + 1);
    {
        let (cz1, sz1) = givens(t[(l + 2, l + 1)], t[(l + 2, l)]);
        rot_cols_right_zero_first(t, l, l + 1, 0, l + 3, cz1, sz1);
        t[(l + 2, l)] = 0.0;
        rot_cols_right_zero_first(h, l, l + 1, 0, row_lim, cz1, sz1);
        rot_cols_right_zero_first(z, l, l + 1, 0, m, cz1, sz1);

        let (cz2, sz2) = givens(t[(l + 2, l + 2)], t[(l + 2, l + 1)]);
        rot_cols_right_zero_first(t, l + 1, l + 2, 0, l + 3, cz2, sz2);
        t[(l + 2, l + 1)] = 0.0;
        rot_cols_right_zero_first(h, l + 1, l + 2, 0, row_lim, cz2, sz2);
        rot_cols_right_zero_first(z, l + 1, l + 2, 0, m, cz2, sz2);

        let (cz3, sz3) = givens(t[(l + 1, l + 1)], t[(l + 1, l)]);
        rot_cols_right_zero_first(t, l, l + 1, 0, l + 2, cz3, sz3);
        t[(l + 1, l)] = 0.0;
        rot_cols_right_zero_first(h, l, l + 1, 0, row_lim, cz3, sz3);
        rot_cols_right_zero_first(z, l, l + 1, 0, m, cz3, sz3);
    }

    // 5. Chase bulge down cols k = l .. r - 2
    for k in l..(r - 1) {
        if k + 3 <= r {
            let (cl_b, sl_b) = givens(h[(k + 2, k)], h[(k + 3, k)]);
            rot_rows(h, k + 2, k + 3, k, m, cl_b, sl_b);
            h[(k + 3, k)] = 0.0;
            rot_rows(t, k + 2, k + 3, k + 1, m, cl_b, sl_b);
            rot_cols(q, k + 2, k + 3, 0, m, cl_b, sl_b);
        }

        let (cl_a, sl_a) = givens(h[(k + 1, k)], h[(k + 2, k)]);
        rot_rows(h, k + 1, k + 2, k, m, cl_a, sl_a);
        h[(k + 2, k)] = 0.0;
        rot_rows(t, k + 1, k + 2, k + 1, m, cl_a, sl_a);
        rot_cols(q, k + 1, k + 2, 0, m, cl_a, sl_a);

        // Restore T upper triangularity in rows k+1 .. min(k+3, r)
        let h_row_lim = (k + 4).min(r + 1);
        if k + 3 <= r {
            let (cz1, sz1) = givens(t[(k + 3, k + 2)], t[(k + 3, k + 1)]);
            rot_cols_right_zero_first(t, k + 1, k + 2, 0, k + 4, cz1, sz1);
            t[(k + 3, k + 1)] = 0.0;
            rot_cols_right_zero_first(h, k + 1, k + 2, 0, h_row_lim, cz1, sz1);
            rot_cols_right_zero_first(z, k + 1, k + 2, 0, m, cz1, sz1);

            let (cz2, sz2) = givens(t[(k + 3, k + 3)], t[(k + 3, k + 2)]);
            rot_cols_right_zero_first(t, k + 2, k + 3, 0, k + 4, cz2, sz2);
            t[(k + 3, k + 2)] = 0.0;
            rot_cols_right_zero_first(h, k + 2, k + 3, 0, h_row_lim, cz2, sz2);
            rot_cols_right_zero_first(z, k + 2, k + 3, 0, m, cz2, sz2);
        }

        let (cz3, sz3) = givens(t[(k + 2, k + 2)], t[(k + 2, k + 1)]);
        rot_cols_right_zero_first(t, k + 1, k + 2, 0, k + 3, cz3, sz3);
        t[(k + 2, k + 1)] = 0.0;
        rot_cols_right_zero_first(h, k + 1, k + 2, 0, h_row_lim, cz3, sz3);
        rot_cols_right_zero_first(z, k + 1, k + 2, 0, m, cz3, sz3);
    }
}

/// Runs the full Moler-Stewart QZ algorithm on a Hessenberg-Triangular pencil (H, T).
pub fn solve_qz(mut ht: HessenbergTriangular) -> QzResult {
    let m = ht.h.nrows();
    let h_norm = mat_frob_norm(&ht.h);
    let t_norm = mat_frob_norm(&ht.t);
    let eps = 1.0e-13;
    let h_floor = eps * (h_norm.max(1.0));
    let t_floor = eps * (t_norm.max(1.0));

    let mut total_iters = 0usize;
    let mut r_end = m;

    while r_end > 1 {
        let r = r_end - 1;
        // 1. Clean negligible subdiagonals of H
        for i in 1..r_end {
            let local_scale = eps * (libm::fabs(ht.h[(i - 1, i - 1)]) + libm::fabs(ht.h[(i, i)]));
            if libm::fabs(ht.h[(i, i - 1)]) <= local_scale.max(h_floor * 1.0e-2) {
                ht.h[(i, i - 1)] = 0.0;
            }
        }

        // 2. Find bottom-most unreduced block [l..=r]
        let mut l = r;
        while l > 0 && ht.h[(l, l - 1)] != 0.0 {
            l -= 1;
        }

        if l == r {
            r_end -= 1;
            continue;
        }

        // 3. Check for zero diagonal entries on T inside [l..=r] (infinite eigenvalues)
        let mut found_zero_t = None;
        for k in (l..=r).rev() {
            if libm::fabs(ht.t[(k, k)]) <= t_floor {
                found_zero_t = Some(k);
                break;
            }
        }
        if let Some(zk) = found_zero_t {
            deflate_zero_t(&mut ht.h, &mut ht.t, &mut ht.q, &mut ht.z, l, r, zk);
            continue;
        }

        // 4. If 2x2 block, test for real split or accept complex conjugate Schur block
        if r == l + 1 {
            let split = qz_step_2x2(&mut ht.h, &mut ht.t, &mut ht.q, &mut ht.z, l);
            if split {
                total_iters += 1;
                if libm::fabs(ht.h[(r, l)]) <= eps * (libm::fabs(ht.h[(l, l)]) + libm::fabs(ht.h[(r, r)])) + h_floor * 1.0e-2 {
                    ht.h[(r, l)] = 0.0;
                    r_end -= 2;
                    continue;
                }
            }
            // Complex 2x2 block (or converged split): deflate 2x2 block
            r_end -= 2;
            continue;
        }

        // 5. Run Francis-Wilkinson implicit double-shift QZ step on [l..=r]
        let mut block_iters = 0usize;
        let max_block_iters = 60 * (r - l + 1);
        while block_iters < max_block_iters {
            total_iters += 1;
            block_iters += 1;
            qz_double_shift_step(&mut ht.h, &mut ht.t, &mut ht.q, &mut ht.z, l, r, block_iters);

            // Check if any subdiagonal deflated or T diagonal vanished
            let mut deflated = false;
            for i in (l + 1)..=r {
                let local_scale = eps * (libm::fabs(ht.h[(i - 1, i - 1)]) + libm::fabs(ht.h[(i, i)]));
                if libm::fabs(ht.h[(i, i - 1)]) <= local_scale.max(h_floor * 1.0e-2) {
                    ht.h[(i, i - 1)] = 0.0;
                    deflated = true;
                }
            }
            if deflated {
                break;
            }
            let mut zero_t = false;
            for k in l..=r {
                if libm::fabs(ht.t[(k, k)]) <= t_floor {
                    zero_t = true;
                    break;
                }
            }
            if zero_t {
                break;
            }
        }
        if block_iters >= max_block_iters {
            // Force deflation on smallest subdiagonal to guarantee termination
            let mut min_i = l + 1;
            let mut min_v = libm::fabs(ht.h[(l + 1, l)]);
            for i in (l + 2)..=r {
                let v = libm::fabs(ht.h[(i, i - 1)]);
                if v < min_v {
                    min_v = v;
                    min_i = i;
                }
            }
            ht.h[(min_i, min_i - 1)] = 0.0;
        }
    }

    // 6. Extract eigenvalues from generalized real Schur form (H, T)
    let mut eigenvalues = alloc::vec::Vec::with_capacity(m);
    let mut i = 0usize;
    while i < m {
        if i + 1 < m && ht.h[(i + 1, i)] != 0.0 {
            let b11 = ht.t[(i, i)];
            let b12 = ht.t[(i, i + 1)];
            let b22 = ht.t[(i + 1, i + 1)];
            let a11 = ht.h[(i, i)];
            let a12 = ht.h[(i, i + 1)];
            let a21 = ht.h[(i + 1, i)];
            let a22 = ht.h[(i + 1, i + 1)];

            if libm::fabs(b11) <= t_floor || libm::fabs(b22) <= t_floor {
                eigenvalues.push(GenEigenvalue { alpha: Complex64::new(a11, 0.0), beta: b11, is_infinite: libm::fabs(b11) <= t_floor });
                eigenvalues.push(GenEigenvalue { alpha: Complex64::new(a22, 0.0), beta: b22, is_infinite: libm::fabs(b22) <= t_floor });
            } else {
                let m11 = a11 / b11;
                let m12 = (a12 - m11 * b12) / b22;
                let m21 = a21 / b11;
                let m22 = (a22 - m21 * b12) / b22;

                let half_tr = 0.5 * (m11 + m22);
                let diff = 0.5 * (m11 - m22);
                let disc = diff * diff + m12 * m21;
                if disc >= 0.0 {
                    let sq = libm::sqrt(disc);
                    eigenvalues.push(GenEigenvalue { alpha: Complex64::new(half_tr + sq, 0.0), beta: 1.0, is_infinite: false });
                    eigenvalues.push(GenEigenvalue { alpha: Complex64::new(half_tr - sq, 0.0), beta: 1.0, is_infinite: false });
                } else {
                    let sq = libm::sqrt(-disc);
                    eigenvalues.push(GenEigenvalue { alpha: Complex64::new(half_tr, sq), beta: 1.0, is_infinite: false });
                    eigenvalues.push(GenEigenvalue { alpha: Complex64::new(half_tr, -sq), beta: 1.0, is_infinite: false });
                }
            }
            i += 2;
        } else {
            let beta = ht.t[(i, i)];
            let alpha = ht.h[(i, i)];
            let inf = libm::fabs(beta) <= t_floor;
            eigenvalues.push(GenEigenvalue {
                alpha: Complex64::new(alpha, 0.0),
                beta: if inf { 0.0 } else { beta },
                is_infinite: inf,
            });
            i += 1;
        }
    }

    QzResult {
        h: ht.h,
        t: ht.t,
        q: ht.q,
        z: ht.z,
        eigenvalues,
        total_iters,
    }
}
