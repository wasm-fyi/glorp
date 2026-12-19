use core::arch::wasm32::{
    f64x2_add, f64x2_mul, f64x2_splat, i64x2_relaxed_laneselect, i64x2_splat, v128, v128_load,
    v128_store,
};
use libm::{fabs, sqrt};
use nalgebra::DMatrix;
use smallvec::SmallVec;

/// Solves small dense linear system A * x = b (dim <= 4) via partial-pivoted Gaussian elimination.
fn solve_small_system(a_in: &[f64], b_in: &[f64], dim: usize) -> [f64; 4] {
    let mut a = [0.0f64; 16];
    let mut b = [0.0f64; 4];
    for i in 0..dim {
        b[i] = b_in[i];
        for j in 0..dim {
            a[i * 4 + j] = a_in[i * dim + j];
        }
    }

    for k in 0..dim {
        let mut piv = k;
        let mut max_v = fabs(a[k * 4 + k]);
        for i in (k + 1)..dim {
            let v = fabs(a[i * 4 + k]);
            if v > max_v {
                max_v = v;
                piv = i;
            }
        }
        if piv != k {
            for j in k..dim {
                let tmp = a[k * 4 + j];
                a[k * 4 + j] = a[piv * 4 + j];
                a[piv * 4 + j] = tmp;
            }
            let tmp = b[k];
            b[k] = b[piv];
            b[piv] = tmp;
        }
        let diag = a[k * 4 + k];
        if fabs(diag) < 1e-18 {
            continue;
        }
        for i in (k + 1)..dim {
            let f = a[i * 4 + k] / diag;
            a[i * 4 + k] = 0.0;
            for j in (k + 1)..dim {
                a[i * 4 + j] -= f * a[k * 4 + j];
            }
            b[i] -= f * b[k];
        }
    }

    let mut x = [0.0f64; 4];
    for i in (0..dim).rev() {
        let mut s = b[i];
        for j in (i + 1)..dim {
            s -= a[i * 4 + j] * x[j];
        }
        let diag = a[i * 4 + i];
        x[i] = if fabs(diag) > 1e-18 { s / diag } else { 0.0 };
    }
    x
}

/// Solves 2x2 continuous Lyapunov equation:
///   S11^T * Y11 + Y11 * S11 + F11^T * F11 = 0
/// where S11 is 2x2, F11 is 2x2 upper triangular, returning 2x2 upper Cholesky factor U11
/// (Y11 = U11^T * U11) and Y11 itself.
fn solve_lyap_2x2(s11: &[f64; 4], f11: &[f64; 4]) -> ([f64; 4], [f64; 4]) {
    let f00 = f11[0];
    let f01 = f11[1];
    let f11_e = f11[3];

    let r0 = -(f00 * f00);
    let r1 = -(f00 * f01);
    let r2 = -(f01 * f01 + f11_e * f11_e);

    let a = s11[0];
    let b = s11[1];
    let c = s11[2];
    let d = s11[3];

    let sys = [
        2.0 * a,
        2.0 * c,
        0.0,
        b,
        a + d,
        c,
        0.0,
        2.0 * b,
        2.0 * d,
    ];
    let rhs = [r0, r1, r2];
    let sol = solve_small_system(&sys, &rhs, 3);
    let y00 = if sol[0] > 0.0 { sol[0] } else { 0.0 };
    let y01 = sol[1];
    let y11 = if sol[2] > 0.0 { sol[2] } else { 0.0 };

    let u00 = sqrt(y00);
    let u01 = if u00 > 1e-16 { y01 / u00 } else { 0.0 };
    let rem = y11 - u01 * u01;
    let u11 = sqrt(if rem > 0.0 { rem } else { 0.0 });

    ([u00, u01, 0.0, u11], [y00, y01, y01, y11])
}

/// Solves k_blk x rem Sylvester equation:
///   S11^T * M + M * S22 = RHS
/// where k_blk is 1 or 2, S22 is rem x rem upper quasi-triangular.
fn solve_sylvester_strip(
    s11: &[f64],
    k_blk: usize,
    s22: &DMatrix<f64>,
    rhs_in: &[f64],
    rem: usize,
) -> Vec<f64> {
    let mut rhs = rhs_in.to_vec();
    let mut m_out = vec![0.0f64; k_blk * rem];

    let mut j = 0;
    while j < rem {
        let is_2x2 = j + 1 < rem && fabs(s22[(j + 1, j)]) > 1e-12;
        if !is_2x2 {
            let s22_jj = s22[(j, j)];
            if k_blk == 1 {
                let denom = s11[0] + s22_jj;
                let mj = if fabs(denom) > 1e-18 {
                    rhs[j] / denom
                } else {
                    0.0
                };
                m_out[j] = mj;
                for c in (j + 1)..rem {
                    rhs[c] -= mj * s22[(j, c)];
                }
            } else {
                let sys = [
                    s11[0] + s22_jj,
                    s11[2],
                    s11[1],
                    s11[3] + s22_jj,
                ];
                let b_vec = [rhs[j], rhs[rem + j]];
                let sol = solve_small_system(&sys, &b_vec, 2);
                m_out[j] = sol[0];
                m_out[rem + j] = sol[1];
                for c in (j + 1)..rem {
                    let s_jc = s22[(j, c)];
                    rhs[c] -= sol[0] * s_jc;
                    rhs[rem + c] -= sol[1] * s_jc;
                }
            }
            j += 1;
        } else {
            let t00 = s22[(j, j)];
            let t01 = s22[(j, j + 1)];
            let t10 = s22[(j + 1, j)];
            let t11 = s22[(j + 1, j + 1)];

            if k_blk == 1 {
                // m0 * (s11 + t00) + m1 * t10 = r0
                // m0 * t01 + m1 * (s11 + t11) = r1
                let sys = [
                    s11[0] + t00,
                    t10,
                    t01,
                    s11[0] + t11,
                ];
                let b_vec = [rhs[j], rhs[j + 1]];
                let sol = solve_small_system(&sys, &b_vec, 2);
                m_out[j] = sol[0];
                m_out[j + 1] = sol[1];
                for c in (j + 2)..rem {
                    rhs[c] -= sol[0] * s22[(j, c)] + sol[1] * s22[(j + 1, c)];
                }
            } else {
                // 4x4 Kronecker system: [m00, m10, m01, m11]
                // S11^T * M + M * T = RHS
                let a = s11[0];
                let b = s11[1];
                let c_s = s11[2];
                let d = s11[3];
                let sys = [
                    a + t00, c_s, t10, 0.0,
                    b, d + t00, 0.0, t10,
                    t01, 0.0, a + t11, c_s,
                    0.0, t01, b, d + t11,
                ];
                let b_vec = [rhs[j], rhs[rem + j], rhs[j + 1], rhs[rem + j + 1]];
                let sol = solve_small_system(&sys, &b_vec, 4);
                m_out[j] = sol[0];
                m_out[rem + j] = sol[1];
                m_out[j + 1] = sol[2];
                m_out[rem + j + 1] = sol[3];
                for c in (j + 2)..rem {
                    let s0 = s22[(j, c)];
                    let s1 = s22[(j + 1, c)];
                    rhs[c] -= sol[0] * s0 + sol[2] * s1;
                    rhs[rem + c] -= sol[1] * s0 + sol[3] * s1;
                }
            }
            j += 2;
        }
    }
    m_out
}

/// Performs thin upper-triangular QR update on an (m_rows x n_cols) matrix in-place
/// (returning the top n_cols x n_cols upper-triangular R factor).
fn householder_upper_r(mat: &mut DMatrix<f64>) -> DMatrix<f64> {
    let m = mat.nrows();
    let n = mat.ncols();
    let steps = m.min(n);

    for k in 0..steps {
        let mut norm2 = 0.0;
        for i in k..m {
            let v = mat[(i, k)];
            norm2 += v * v;
        }
        let norm = sqrt(norm2);
        if norm < 1e-18 {
            continue;
        }
        let alpha = if mat[(k, k)] >= 0.0 { -norm } else { norm };
        let mut v = vec![0.0f64; m - k];
        v[0] = mat[(k, k)] - alpha;
        let mut v_norm2 = v[0] * v[0];
        for i in (k + 1)..m {
            v[i - k] = mat[(i, k)];
            v_norm2 += v[i - k] * v[i - k];
        }
        if v_norm2 < 1e-30 {
            continue;
        }
        let beta = 2.0 / v_norm2;

        mat[(k, k)] = alpha;
        for i in (k + 1)..m {
            mat[(i, k)] = 0.0;
        }
        for j in (k + 1)..n {
            let mut dot = 0.0;
            for i in k..m {
                dot += v[i - k] * mat[(i, j)];
            }
            let scale = beta * dot;
            for i in k..m {
                mat[(i, j)] -= scale * v[i - k];
            }
        }
    }

    let mut r = DMatrix::zeros(n, n);
    for i in 0..n.min(m) {
        for j in i..n {
            r[(i, j)] = mat[(i, j)];
        }
    }
    r
}

/// Vectorized matrix multiplication C = A * B using Wasm 3.0 relaxed-simd lane selection.
pub fn matmul_relaxed(a: &DMatrix<f64>, b: &DMatrix<f64>) -> DMatrix<f64> {
    let m = a.nrows();
    let k = a.ncols();
    let n = b.ncols();
    let mut c = DMatrix::zeros(m, n);
    let mask = i64x2_splat(-1);
    let zero = f64x2_splat(0.0);

    // Column-major friendly accumulation (nalgebra DMatrix is column-major)
    let a_slice: &[f64] = a.as_slice();
    let b_slice: &[f64] = b.as_slice();
    let c_slice: &mut [f64] = c.as_mut_slice();

    for j in 0..n {
        let b_col = &b_slice[(j * k)..((j + 1) * k)];
        let c_col = &mut c_slice[(j * m)..((j + 1) * m)];
        for p in 0..k {
            let bpj = f64x2_splat(b_col[p]);
            let a_col = &a_slice[(p * m)..((p + 1) * m)];
            let mut i = 0;
            while i + 1 < m {
                unsafe {
                    let va = i64x2_relaxed_laneselect(
                        v128_load(a_col.as_ptr().add(i) as *const v128),
                        zero,
                        mask,
                    );
                    let vc = v128_load(c_col.as_ptr().add(i) as *const v128);
                    let sum: v128 = f64x2_add(vc, f64x2_mul(va, bpj));
                    v128_store(c_col.as_mut_ptr().add(i) as *mut v128, sum);
                }
                i += 2;
            }
            if i < m {
                c_col[i] += a_col[i] * b_col[p];
            }
        }
    }
    c
}

/// Tail-recursive Hammarling solver on the Schur-transformed system:
///   S^T * (U^T U) + (U^T U) * S + F^T * F = 0
/// filling upper-triangular U at offset `k0`.
fn hammarling_schur_step(
    s: &DMatrix<f64>,
    f_cur: &DMatrix<f64>,
    u_out: &mut DMatrix<f64>,
    k0: usize,
) {
    let n = s.nrows();
    if k0 >= n {
        return;
    }

    let rem_total = n - k0;
    let is_2x2 = k0 + 1 < n && fabs(s[(k0 + 1, k0)]) > 1e-12;
    let k_blk = if is_2x2 { 2 } else { 1 };
    let rem = rem_total - k_blk;

    if k_blk == 1 {
        let s11 = s[(k0, k0)];
        let f11 = f_cur[(0, 0)];
        let denom = sqrt((-2.0 * s11).max(1e-18));
        let u11 = fabs(f11) / denom;
        let sgn_u = if f11 >= 0.0 { 1.0 } else { -1.0 };
        let u11_signed = sgn_u * u11;
        u_out[(k0, k0)] = u11_signed;

        if rem > 0 {
            let mut rhs = SmallVec::<[f64; 64]>::with_capacity(rem);
            let y11 = u11_signed * u11_signed;
            for c in 0..rem {
                let s12_c = s[(k0, k0 + 1 + c)];
                let f12_c = f_cur[(0, 1 + c)];
                rhs.push(-(y11 * s12_c + f11 * f12_c));
            }
            let s22_view = s.view((k0 + 1, k0 + 1), (rem, rem)).clone_owned();
            let m_vec = solve_sylvester_strip(&[s11], 1, &s22_view, &rhs, rem);

            let mut g_row = SmallVec::<[f64; 64]>::with_capacity(rem);
            let alpha = if fabs(u11_signed) > 1e-16 {
                f11 / u11_signed
            } else {
                denom
            };
            for c in 0..rem {
                let u12_c = if fabs(u11_signed) > 1e-16 {
                    m_vec[c] / u11_signed
                } else {
                    0.0
                };
                u_out[(k0, k0 + 1 + c)] = u12_c;
                g_row.push(f_cur[(0, 1 + c)] - alpha * u12_c);
            }

            let mut stacked = DMatrix::zeros(rem + 1, rem);
            for i in 0..rem {
                for j in i..rem {
                    stacked[(i, j)] = f_cur[(1 + i, 1 + j)];
                }
            }
            for j in 0..rem {
                stacked[(rem, j)] = g_row[j];
            }
            let f_next = householder_upper_r(&mut stacked);
            return hammarling_schur_step(s, &f_next, u_out, k0 + 1);
        }
    } else {
        let s11 = [
            s[(k0, k0)],
            s[(k0, k0 + 1)],
            s[(k0 + 1, k0)],
            s[(k0 + 1, k0 + 1)],
        ];
        let f11 = [
            f_cur[(0, 0)],
            f_cur[(0, 1)],
            0.0,
            f_cur[(1, 1)],
        ];
        let (u11, y11) = solve_lyap_2x2(&s11, &f11);
        u_out[(k0, k0)] = u11[0];
        u_out[(k0, k0 + 1)] = u11[1];
        u_out[(k0 + 1, k0 + 1)] = u11[3];

        if rem > 0 {
            let mut rhs = vec![0.0f64; 2 * rem];
            for c in 0..rem {
                let s12_0 = s[(k0, k0 + 2 + c)];
                let s12_1 = s[(k0 + 1, k0 + 2 + c)];
                let f12_0 = f_cur[(0, 2 + c)];
                let f12_1 = f_cur[(1, 2 + c)];
                rhs[c] = -(y11[0] * s12_0 + y11[1] * s12_1 + f11[0] * f12_0);
                rhs[rem + c] =
                    -(y11[2] * s12_0 + y11[3] * s12_1 + f11[1] * f12_0 + f11[3] * f12_1);
            }
            let s22_view = s.view((k0 + 2, k0 + 2), (rem, rem)).clone_owned();
            let m_vec = solve_sylvester_strip(&s11, 2, &s22_view, &rhs, rem);

            // U12 = U11^{-T} * M
            let mut u12 = vec![0.0f64; 2 * rem];
            for c in 0..rem {
                let u0_val = if fabs(u11[0]) > 1e-16 {
                    m_vec[c] / u11[0]
                } else {
                    0.0
                };
                let u1_val = if fabs(u11[3]) > 1e-16 {
                    (m_vec[rem + c] - u11[1] * u0_val) / u11[3]
                } else {
                    0.0
                };
                u12[c] = u0_val;
                u12[rem + c] = u1_val;
                u_out[(k0, k0 + 2 + c)] = u0_val;
                u_out[(k0 + 1, k0 + 2 + c)] = u1_val;
            }

            // alpha_mat = F11 * U11^{-1}
            let a00 = if fabs(u11[0]) > 1e-16 { f11[0] / u11[0] } else { 0.0 };
            let a01 = if fabs(u11[3]) > 1e-16 {
                (f11[1] - a00 * u11[1]) / u11[3]
            } else {
                0.0
            };
            let a11 = if fabs(u11[3]) > 1e-16 { f11[3] / u11[3] } else { 0.0 };

            let mut stacked = DMatrix::zeros(rem + 2, rem);
            for i in 0..rem {
                for j in i..rem {
                    stacked[(i, j)] = f_cur[(2 + i, 2 + j)];
                }
            }
            for c in 0..rem {
                let g0 = f_cur[(0, 2 + c)] - (a00 * u12[c] + a01 * u12[rem + c]);
                let g1 = f_cur[(1, 2 + c)] - a11 * u12[rem + c];
                stacked[(rem, c)] = g0;
                stacked[(rem + 1, c)] = g1;
            }
            let f_next = householder_upper_r(&mut stacked);
            return hammarling_schur_step(s, &f_next, u_out, k0 + 2);
        }
    }
}

/// Computes the upper-triangular Cholesky factor R (where X = R^T * R) solving
/// the continuous Lyapunov equation:
///   A * X + X * A^T + B * B^T = 0
/// directly via Hammarling's algorithm without squaring condition numbers.
pub fn solve_lyapunov_hammarling(a: &DMatrix<f64>, b: &DMatrix<f64>) -> DMatrix<f64> {
    let n = a.nrows();
    // Compute Real Schur decomposition of A^T: A^T = Q * S * Q^T
    let schur = a.transpose().schur();
    let (q, s) = schur.unpack();

    // Form B^T * Q (m x n) and compute upper-triangular F such that F^T * F = Q^T * B * B^T * Q
    let bt_q = matmul_relaxed(&b.transpose(), &q);
    let mut f_buf = DMatrix::zeros(bt_q.nrows().max(n), n);
    for i in 0..bt_q.nrows() {
        for j in 0..n {
            f_buf[(i, j)] = bt_q[(i, j)];
        }
    }
    let f0 = householder_upper_r(&mut f_buf);

    // Solve S^T * (U^T U) + (U^T U) * S + F^T * F = 0
    let mut u_schur = DMatrix::zeros(n, n);
    hammarling_schur_step(&s, &f0, &mut u_schur, 0);

    // Rotate back: X = Q * U^T * U * Q^T = (U * Q^T)^T * (U * Q^T) -> QR gives final upper-triangular R
    let mut u_qt = matmul_relaxed(&u_schur, &q.transpose());
    householder_upper_r(&mut u_qt)
}
