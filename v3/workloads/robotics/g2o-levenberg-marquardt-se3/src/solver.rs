use nalgebra::{Matrix3, Vector3, Vector6};
use rustc_hash::FxHashMap;
use smallvec::SmallVec;

use crate::graph::{eval_pose_edge, eval_reproj, huber_loss, FactorGraph};
use crate::se3::Se3;
use crate::simd_ops::{relaxed_axpy_6, relaxed_rank1_6x6, relaxed_schur_block_6x6};

#[link(wasm_import_module = "schur64")]
extern "C" {
    fn schur64_init(n_dim: i32);
    fn schur64_add_entry(row: i32, col: i32, val: f64);
    fn schur64_add_rhs(row: i32, val: f64);
    fn schur64_add_diag(row: i32, val: f64);
    fn schur64_get_sol(row: i32) -> f64;
    fn schur64_cholesky_solve() -> i32;
    pub fn schur64_reset_stats();
    pub fn schur64_trace_digest() -> u64;
}

pub struct LmStats {
    pub initial_chi2: f64,
    pub final_chi2: f64,
    pub accepted_steps: u32,
    pub rejected_steps: u32,
}

fn evaluate_chi2(g: &FactorGraph, poses: &[Se3], landmarks: &[Vector3<f64>]) -> f64 {
    let mut total = 0.0;

    /* Gauge anchor prior on pose 0 */
    let e0 = g.anchor_pose0.inverse().compose(&poses[0]).log();
    total += 1e4 * e0.norm_squared();

    for f in &g.reproj {
        if let Some((err, _, _)) = eval_reproj(&g.cam, &poses[f.pose_id], &landmarks[f.lm_id], &f.meas) {
            let s = f.info_diag * err.norm_squared();
            let (cost, _) = huber_loss(s, f.huber_delta);
            total += cost;
        }
    }

    for pe in &g.pose_edges {
        let (err, _, _) = eval_pose_edge(&poses[pe.pose_i], &poses[pe.pose_j], &pe.meas_ij);
        let s = pe.rot_info * (err[0] * err[0] + err[1] * err[1] + err[2] * err[2])
            + pe.trans_info * (err[3] * err[3] + err[4] * err[4] + err[5] * err[5]);
        let (cost, _) = huber_loss(s, pe.huber_delta);
        total += cost;
    }

    total
}

struct LmSchurCache {
    c_inv: Matrix3<f64>,
    g_l: Vector3<f64>,
    /* (pose_id, E_ij as 6x3 row-major) */
    cross: SmallVec<[(usize, [[f64; 3]; 6]); 8]>,
}

/// Levenberg-Marquardt optimizer using Memory64 Schur-complement marginalization
pub fn solve_lm_schur(g: &mut FactorGraph, max_iters: usize) -> LmStats {
    let n_poses = g.poses.len();
    let n_dim = n_poses * 6;

    let initial_chi2 = evaluate_chi2(g, &g.poses, &g.landmarks);
    let mut cur_chi2 = initial_chi2;
    let mut lambda = 1e-2_f64;
    let mut nu = 2.0_f64;
    let mut accepted = 0u32;
    let mut rejected = 0u32;

    let mut lm_caches: Vec<LmSchurCache> = Vec::with_capacity(g.landmarks.len());
    let mut pose_blocks: FxHashMap<(usize, usize), [f64; 36]> = FxHashMap::default();
    let mut pose_rhs: Vec<[f64; 6]> = vec![[0.0; 6]; n_poses];
    let mut dx_c = vec![Vector6::<f64>::zeros(); n_poses];

    for _iter in 0..max_iters {
        pose_blocks.clear();
        for r in &mut pose_rhs {
            *r = [0.0; 6];
        }
        lm_caches.clear();

        /* 1. Gauge prior on pose 0 */
        {
            let e0 = g.anchor_pose0.inverse().compose(&g.poses[0]).log();
            let b0 = pose_blocks.entry((0, 0)).or_insert([0.0; 36]);
            for k in 0..6 {
                b0[k * 6 + k] += 1e4;
                pose_rhs[0][k] -= 1e4 * e0[k];
            }
        }

        /* 2. Accumulate SE(3) odometry & loop-closure pose-pose blocks with Relaxed-SIMD */
        for pe in &g.pose_edges {
            let (err, j_i, j_j) = eval_pose_edge(&g.poses[pe.pose_i], &g.poses[pe.pose_j], &pe.meas_ij);
            let s = pe.rot_info * (err[0] * err[0] + err[1] * err[1] + err[2] * err[2])
                + pe.trans_info * (err[3] * err[3] + err[4] * err[4] + err[5] * err[5]);
            let (_, hw) = huber_loss(s, pe.huber_delta);

            let mut h_ii = [0.0f64; 36];
            let mut h_jj = [0.0f64; 36];
            let mut h_ij = [0.0f64; 36];
            for row in 0..6 {
                let w = hw * if row < 3 { pe.rot_info } else { pe.trans_info };
                let ri = [j_i[(row, 0)], j_i[(row, 1)], j_i[(row, 2)], j_i[(row, 3)], j_i[(row, 4)], j_i[(row, 5)]];
                let rj = [j_j[(row, 0)], j_j[(row, 1)], j_j[(row, 2)], j_j[(row, 3)], j_j[(row, 4)], j_j[(row, 5)]];
                relaxed_rank1_6x6(&mut h_ii, &ri, w);
                relaxed_rank1_6x6(&mut h_jj, &rj, w);
                relaxed_axpy_6(&mut pose_rhs[pe.pose_i], &ri, -w * err[row]);
                relaxed_axpy_6(&mut pose_rhs[pe.pose_j], &rj, -w * err[row]);
                for a in 0..6 {
                    let wa = w * ri[a];
                    for b in 0..6 {
                        h_ij[a * 6 + b] += wa * rj[b];
                    }
                }
            }

            let e_ii = pose_blocks.entry((pe.pose_i, pe.pose_i)).or_insert([0.0; 36]);
            for k in 0..36 { e_ii[k] += h_ii[k]; }
            let e_jj = pose_blocks.entry((pe.pose_j, pe.pose_j)).or_insert([0.0; 36]);
            for k in 0..36 { e_jj[k] += h_jj[k]; }

            let (lo, hi, transpose_ij) = if pe.pose_i <= pe.pose_j {
                (pe.pose_i, pe.pose_j, false)
            } else {
                (pe.pose_j, pe.pose_i, true)
            };
            let e_lo = pose_blocks.entry((lo, hi)).or_insert([0.0; 36]);
            if !transpose_ij {
                for k in 0..36 { e_lo[k] += h_ij[k]; }
            } else {
                for r in 0..6 {
                    for c in 0..6 {
                        e_lo[r * 6 + c] += h_ij[c * 6 + r];
                    }
                }
            }
        }

        /* 3. Build reprojection normal equations and per-landmark Schur blocks */
        for lm_id in 0..g.landmarks.len() {
            let obs_list = &g.lm_obs[lm_id];
            if obs_list.is_empty() {
                lm_caches.push(LmSchurCache {
                    c_inv: Matrix3::zeros(),
                    g_l: Vector3::zeros(),
                    cross: SmallVec::new(),
                });
                continue;
            }

            let mut h_ll = Matrix3::<f64>::zeros();
            let mut g_l = Vector3::<f64>::zeros();
            let mut cross: SmallVec<[(usize, [[f64; 3]; 6]); 8]> = SmallVec::new();

            for &fid in obs_list {
                let f = &g.reproj[fid];
                let Some((err, j_p, j_l)) = eval_reproj(&g.cam, &g.poses[f.pose_id], &g.landmarks[lm_id], &f.meas) else {
                    continue;
                };
                let s = f.info_diag * err.norm_squared();
                let (_, hw) = huber_loss(s, f.huber_delta);
                let w = f.info_diag * hw;

                /* Camera diagonal block H_cc += w * J_p^T J_p using Relaxed-SIMD */
                let mut h_pp = [0.0f64; 36];
                let jp0 = [j_p[(0, 0)], j_p[(0, 1)], j_p[(0, 2)], j_p[(0, 3)], j_p[(0, 4)], j_p[(0, 5)]];
                let jp1 = [j_p[(1, 0)], j_p[(1, 1)], j_p[(1, 2)], j_p[(1, 3)], j_p[(1, 4)], j_p[(1, 5)]];
                relaxed_rank1_6x6(&mut h_pp, &jp0, w);
                relaxed_rank1_6x6(&mut h_pp, &jp1, w);
                relaxed_axpy_6(&mut pose_rhs[f.pose_id], &jp0, -w * err[0]);
                relaxed_axpy_6(&mut pose_rhs[f.pose_id], &jp1, -w * err[1]);

                let blk = pose_blocks.entry((f.pose_id, f.pose_id)).or_insert([0.0; 36]);
                for k in 0..36 { blk[k] += h_pp[k]; }

                /* Landmark block H_ll += w * J_l^T J_l and g_l -= w * J_l^T e */
                h_ll += w * (j_l.transpose() * j_l);
                g_l -= w * (j_l.transpose() * err);

                /* Cross block E_ij = w * J_p^T J_l (6x3) */
                let mut e_mat = [[0.0f64; 3]; 6];
                for r in 0..6 {
                    for c in 0..3 {
                        e_mat[r][c] = w * (j_p[(0, r)] * j_l[(0, c)] + j_p[(1, r)] * j_l[(1, c)]);
                    }
                }
                cross.push((f.pose_id, e_mat));
            }

            /* Apply LM damping to landmark 3x3 block and invert */
            for d in 0..3 {
                h_ll[(d, d)] += lambda * (h_ll[(d, d)].max(1.0)) + 1e-6;
            }
            let c_inv = h_ll.try_inverse().unwrap_or_else(Matrix3::zeros);

            lm_caches.push(LmSchurCache { c_inv, g_l, cross });
        }

        /* 4. Assemble reduced camera Schur complement S = H_cc - E C^{-1} E^T directly into Memory64 */
        unsafe {
            schur64_init(n_dim as i32);
        }

        /* Write upper/symmetric camera blocks and RHS into memory64 */
        for (&(pi, pj), blk) in &pose_blocks {
            let r0 = pi * 6;
            let c0 = pj * 6;
            unsafe {
                if pi == pj {
                    for r in 0..6 {
                        for c in 0..6 {
                            schur64_add_entry((r0 + r) as i32, (c0 + c) as i32, blk[r * 6 + c]);
                        }
                    }
                } else {
                    for r in 0..6 {
                        for c in 0..6 {
                            let v = blk[r * 6 + c];
                            schur64_add_entry((r0 + r) as i32, (c0 + c) as i32, v);
                            schur64_add_entry((c0 + c) as i32, (r0 + r) as i32, v);
                        }
                    }
                }
            }
        }

        for pi in 0..n_poses {
            let r0 = pi * 6;
            unsafe {
                for r in 0..6 {
                    schur64_add_rhs((r0 + r) as i32, pose_rhs[pi][r]);
                    let diag_val = pose_blocks.get(&(pi, pi)).map_or(1.0, |b| b[r * 6 + r].max(1.0));
                    schur64_add_diag((r0 + r) as i32, lambda * diag_val + 1e-6);
                }
            }
        }

        /* Subtract landmark Schur complement blocks E_i * C_j^{-1} * E_k^T into memory64 */
        let mut schur_tmp = [0.0f64; 36];
        for cache in &lm_caches {
            let m = cache.cross.len();
            if m == 0 {
                continue;
            }
            /* Precompute Y_a = E_a * C_inv (6x3) for each observing camera a */
            let mut y_list: SmallVec<[(usize, [[f64; 3]; 6]); 8]> = SmallVec::with_capacity(m);
            let cinv_g = cache.c_inv * cache.g_l;

            for &(pi, ref e_a) in &cache.cross {
                let mut y = [[0.0f64; 3]; 6];
                for r in 0..6 {
                    for c in 0..3 {
                        y[r][c] = e_a[r][0] * cache.c_inv[(0, c)]
                            + e_a[r][1] * cache.c_inv[(1, c)]
                            + e_a[r][2] * cache.c_inv[(2, c)];
                    }
                }
                /* RHS update: b_S[pi] -= E_a * C_inv * g_l */
                let r0 = pi * 6;
                unsafe {
                    for r in 0..6 {
                        let sub_rhs = e_a[r][0] * cinv_g[0] + e_a[r][1] * cinv_g[1] + e_a[r][2] * cinv_g[2];
                        schur64_add_rhs((r0 + r) as i32, -sub_rhs);
                    }
                }
                y_list.push((pi, y));
            }

            /* Outer camera pairs (a, b): S[pi, pk] -= Y_a * E_b^T */
            for a in 0..m {
                let (pi, ref y_a) = y_list[a];
                let r0 = pi * 6;
                for b in a..m {
                    let (pk, ref e_b) = cache.cross[b];
                    let c0 = pk * 6;
                    relaxed_schur_block_6x6(y_a, e_b, &mut schur_tmp);
                    unsafe {
                        if a == b {
                            for r in 0..6 {
                                for c in 0..6 {
                                    schur64_add_entry((r0 + r) as i32, (c0 + c) as i32, -schur_tmp[r * 6 + c]);
                                }
                            }
                        } else {
                            for r in 0..6 {
                                for c in 0..6 {
                                    let v = -schur_tmp[r * 6 + c];
                                    schur64_add_entry((r0 + r) as i32, (c0 + c) as i32, v);
                                    schur64_add_entry((c0 + c) as i32, (r0 + r) as i32, v);
                                }
                            }
                        }
                    }
                }
            }
        }

        /* 5. Solve S * dx_c = b_S via in-place Cholesky inside Wasm 3.0 Memory64 */
        let ok = unsafe { schur64_cholesky_solve() };
        if ok == 0 {
            lambda = (lambda * nu).min(1e8);
            nu *= 2.0;
            rejected += 1;
            continue;
        }

        let mut max_step = 0.0f64;
        for pi in 0..n_poses {
            let r0 = pi * 6;
            let mut v = Vector6::<f64>::zeros();
            for r in 0..6 {
                let val = unsafe { schur64_get_sol((r0 + r) as i32) };
                v[r] = val;
                if val.abs() > max_step {
                    max_step = val.abs();
                }
            }
            dx_c[pi] = v;
        }

        /* 6. Back-substitute landmark steps dx_l = C_inv * (g_l - sum E_ij^T dx_c[i]) */
        let mut cand_poses = g.poses.clone();
        for pi in 0..n_poses {
            cand_poses[pi] = cand_poses[pi].retract_left(&dx_c[pi]);
            cand_poses[pi].orthonormalize();
        }

        let mut cand_lms = g.landmarks.clone();
        for (lm_id, cache) in lm_caches.iter().enumerate() {
            if cache.cross.is_empty() {
                continue;
            }
            let mut rhs = cache.g_l;
            for &(pi, ref e_a) in &cache.cross {
                let dxi = &dx_c[pi];
                for c in 0..3 {
                    let mut dot = 0.0;
                    for r in 0..6 {
                        dot += e_a[r][c] * dxi[r];
                    }
                    rhs[c] -= dot;
                }
            }
            let dxl = cache.c_inv * rhs;
            cand_lms[lm_id] += dxl;
        }

        /* 7. Trust-region step acceptance & Nielsen damping update */
        let new_chi2 = evaluate_chi2(g, &cand_poses, &cand_lms);
        if new_chi2 < cur_chi2 {
            let ratio = (cur_chi2 - new_chi2) / (cur_chi2.max(1e-9));
            g.poses = cand_poses;
            g.landmarks = cand_lms;
            cur_chi2 = new_chi2;
            let factor = (1.0 - (2.0 * ratio.min(1.0) - 1.0).powi(3)).max(1.0 / 3.0);
            lambda = (lambda * factor).max(1e-7);
            nu = 2.0;
            accepted += 1;
            if max_step < 1e-5 {
                break;
            }
        } else {
            lambda = (lambda * nu).min(1e8);
            nu *= 2.0;
            rejected += 1;
        }
    }

    LmStats {
        initial_chi2,
        final_chi2: cur_chi2,
        accepted_steps: accepted,
        rejected_steps: rejected,
    }
}
