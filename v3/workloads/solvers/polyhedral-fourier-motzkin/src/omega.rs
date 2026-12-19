//! Pugh's Omega Test: Equality Mod-Hat Elimination, Fourier-Motzkin Real/Dark Shadow,
//! and Exact Gray-Shadow Splintering for Integer Satisfiability.

use crate::constraint::{simplify_system, Coeffs, EqRow, Ineq, PolySystem};

#[derive(Clone, Copy, Default)]
pub struct OmegaStats {
    pub eq_eliminations: u32,
    pub mod_hat_steps: u32,
    pub fm_projections: u32,
    pub dark_shadow_hits: u32,
    pub gray_splinters: u32,
    pub max_depth: u32,
}

fn remove_var_from_coeffs(a: &mut Coeffs, col: usize) {
    a.remove(col);
}

fn substitute_unit_eq(sys: &mut PolySystem, pivot_eq: &EqRow, col: usize) {
    // pivot_eq: sign * x_col + sum_{j != col} a_j x_j + c == 0  (where pivot_eq.a[col] == +-1)
    let sign = pivot_eq.a[col]; // +1 or -1
    // x_col = -sign * (sum_{j != col} a_j x_j + c)
    for eq in sys.eqs.iter_mut() {
        let k = eq.a[col];
        if k != 0 {
            let factor = -sign * k;
            for j in 0..sys.num_vars {
                if j != col {
                    eq.a[j] = eq.a[j].saturating_add(factor.saturating_mul(pivot_eq.a[j]));
                }
            }
            eq.c = eq.c.saturating_add(factor.saturating_mul(pivot_eq.c));
            eq.a[col] = 0;
        }
    }
    for ineq in sys.ineqs.iter_mut() {
        let k = ineq.a[col];
        if k != 0 {
            let factor = -sign * k;
            for j in 0..sys.num_vars {
                if j != col {
                    ineq.a[j] = ineq.a[j].saturating_add(factor.saturating_mul(pivot_eq.a[j]));
                }
            }
            ineq.c = ineq.c.saturating_add(factor.saturating_mul(pivot_eq.c));
            ineq.a[col] = 0;
        }
    }
    for eq in sys.eqs.iter_mut() {
        remove_var_from_coeffs(&mut eq.a, col);
    }
    for ineq in sys.ineqs.iter_mut() {
        remove_var_from_coeffs(&mut ineq.a, col);
    }
    sys.num_vars -= 1;
}

/// Centered remainder `z - m * round(z / m)` in `[-floor(m/2), floor(m/2)]`.
#[inline]
fn mod_hat(z: i64, m: i64) -> i64 {
    let r = z.rem_euclid(m);
    if 2 * r > m {
        r - m
    } else {
        r
    }
}

/// Pugh's mod-hat transformation when no equality has a unit coefficient.
fn apply_mod_hat_step(sys: &mut PolySystem, eq_idx: usize, col: usize) {
    let mut eq = sys.eqs[eq_idx].clone();
    if eq.a[col] < 0 {
        for v in eq.a.iter_mut() {
            *v = -*v;
        }
        eq.c = -eq.c;
    }
    let a_k = eq.a[col];
    let m = a_k + 1;

    // Substitute x_col = m * sigma + sum_{j != col} mod_hat(eq.a[j], m) * x_j + mod_hat(eq.c, m)
    let mut mh_a = Coeffs::with_capacity(sys.num_vars);
    for j in 0..sys.num_vars {
        if j == col {
            mh_a.push(m);
        } else {
            mh_a.push(mod_hat(eq.a[j], m));
        }
    }
    let mh_c = mod_hat(eq.c, m);

    for (idx, e) in sys.eqs.iter_mut().enumerate() {
        if idx == eq_idx {
            // Transformed equation: a_k * sigma + sum_{j != col} (q_j + mh_j) x_j + (q_c + mh_c) == 0
            for j in 0..sys.num_vars {
                if j != col {
                    let qj = (e.a[j] - mh_a[j]) / m;
                    e.a[j] = qj + mh_a[j];
                }
            }
            let qc = (e.c - mh_c) / m;
            e.c = qc + mh_c;
            e.a[col] = a_k;
        } else {
            let coeff = e.a[col];
            if coeff != 0 {
                e.a[col] = coeff * m;
                for j in 0..sys.num_vars {
                    if j != col {
                        e.a[j] += coeff * mh_a[j];
                    }
                }
                e.c += coeff * mh_c;
            }
        }
    }

    for ineq in sys.ineqs.iter_mut() {
        let coeff = ineq.a[col];
        if coeff != 0 {
            ineq.a[col] = coeff * m;
            for j in 0..sys.num_vars {
                if j != col {
                    ineq.a[j] += coeff * mh_a[j];
                }
            }
            ineq.c += coeff * mh_c;
        }
    }
}

fn eliminate_equalities(sys: &mut PolySystem, stats: &mut OmegaStats) -> bool {
    loop {
        if !simplify_system(sys) {
            return false;
        }
        if sys.eqs.is_empty() {
            return true;
        }

        // Look for any equality with a +-1 coefficient
        let mut unit_found: Option<(usize, usize)> = None;
        for (ei, eq) in sys.eqs.iter().enumerate() {
            for col in 0..sys.num_vars {
                if eq.a[col].abs() == 1 {
                    unit_found = Some((ei, col));
                    break;
                }
            }
            if unit_found.is_some() {
                break;
            }
        }

        if let Some((ei, col)) = unit_found {
            let pivot = sys.eqs.swap_remove(ei);
            substitute_unit_eq(sys, &pivot, col);
            stats.eq_eliminations += 1;
            continue;
        }

        // No unit coefficient: find smallest |a_k| > 1 and apply mod-hat step
        let mut best: Option<(i64, usize, usize)> = None;
        for (ei, eq) in sys.eqs.iter().enumerate() {
            for col in 0..sys.num_vars {
                let abs_v = eq.a[col].abs();
                if abs_v > 1 {
                    match best {
                        None => best = Some((abs_v, ei, col)),
                        Some((b_v, _, _)) if abs_v < b_v => best = Some((abs_v, ei, col)),
                        _ => {}
                    }
                }
            }
        }
        if let Some((_, ei, col)) = best {
            apply_mod_hat_step(sys, ei, col);
            stats.mod_hat_steps += 1;
        } else {
            return false;
        }
    }
}

fn combine_lu(l_row: &Ineq, u_row: &Ineq, col: usize, dark_offset: i64) -> Ineq {
    // l_row has alpha = l_row.a[col] > 0: alpha * x_k >= -sum_{j!=k} l_j x_j - l_c
    // u_row has -beta = u_row.a[col] < 0 (beta > 0): beta * x_k <= sum_{j!=k} u_j x_j + u_c
    // Combined: beta * l_row + alpha * u_row >= dark_offset
    let alpha = l_row.a[col];
    let beta = -u_row.a[col];
    let mut a = Coeffs::with_capacity(l_row.a.len() - 1);
    for j in 0..l_row.a.len() {
        if j != col {
            let v = beta
                .saturating_mul(l_row.a[j])
                .saturating_add(alpha.saturating_mul(u_row.a[j]));
            a.push(v);
        }
    }
    let c = beta
        .saturating_mul(l_row.c)
        .saturating_add(alpha.saturating_mul(u_row.c))
        .saturating_sub(dark_offset);
    Ineq { a, c }
}

fn project_without_col(zeros: &[&Ineq], num_vars: usize, col: usize) -> PolySystem {
    let mut ineqs = Vec::with_capacity(zeros.len());
    for z in zeros {
        let mut a = Coeffs::with_capacity(num_vars - 1);
        for j in 0..num_vars {
            if j != col {
                a.push(z.a[j]);
            }
        }
        ineqs.push(Ineq { a, c: z.c });
    }
    PolySystem {
        num_vars: num_vars - 1,
        eqs: Vec::new(),
        ineqs,
    }
}

pub fn solve_omega_sat(mut sys: PolySystem, depth: u32, stats: &mut OmegaStats) -> bool {
    if depth > stats.max_depth {
        stats.max_depth = depth;
    }
    if depth > 48 {
        return false;
    }
    if !eliminate_equalities(&mut sys, stats) {
        return false;
    }
    if sys.ineqs.is_empty() {
        return true;
    }
    if sys.num_vars == 0 {
        return sys.ineqs.iter().all(|r| r.c >= 0);
    }

    // Choose elimination variable minimizing (L_cnt * U_cnt) and preferring exact (alpha=1 or beta=1)
    let mut best_col = 0usize;
    let mut best_cost = u64::MAX;
    for col in 0..sys.num_vars {
        let mut l_cnt = 0u64;
        let mut u_cnt = 0u64;
        let mut max_a = 0i64;
        let mut max_b = 0i64;
        for r in &sys.ineqs {
            let v = r.a[col];
            if v > 0 {
                l_cnt += 1;
                if v > max_a {
                    max_a = v;
                }
            } else if v < 0 {
                u_cnt += 1;
                if -v > max_b {
                    max_b = -v;
                }
            }
        }
        let is_exact = max_a <= 1 || max_b <= 1;
        let penalty = if is_exact { 0 } else { 1_000_000 };
        let cost = penalty + l_cnt * u_cnt * 100 + (max_a.min(max_b) as u64);
        if cost < best_cost {
            best_cost = cost;
            best_col = col;
        }
    }

    let mut lowers = Vec::new();
    let mut uppers = Vec::new();
    let mut zeros = Vec::new();
    let mut max_alpha = 0i64;
    let mut max_beta = 0i64;

    for r in &sys.ineqs {
        let v = r.a[best_col];
        if v > 0 {
            if v > max_alpha {
                max_alpha = v;
            }
            lowers.push(r);
        } else if v < 0 {
            if -v > max_beta {
                max_beta = -v;
            }
            uppers.push(r);
        } else {
            zeros.push(r);
        }
    }

    // One-sided unbounded variable: integer solution exists iff zeros are satisfiable
    if lowers.is_empty() || uppers.is_empty() {
        let z_sys = project_without_col(&zeros, sys.num_vars, best_col);
        return solve_omega_sat(z_sys, depth + 1, stats);
    }

    stats.fm_projections += 1;

    // 1. Real Shadow (exact if max_alpha == 1 or max_beta == 1)
    let is_exact_proj = max_alpha == 1 || max_beta == 1;
    let mut real_sys = project_without_col(&zeros, sys.num_vars, best_col);
    real_sys.ineqs.reserve(lowers.len() * uppers.len());
    for l in &lowers {
        for u in &uppers {
            real_sys.ineqs.push(combine_lu(l, u, best_col, 0));
        }
    }

    if is_exact_proj {
        return solve_omega_sat(real_sys, depth + 1, stats);
    }

    // Must check Real Shadow first; if real shadow is UNSAT, integer system is definitely UNSAT
    if !solve_omega_sat(real_sys, depth + 1, stats) {
        return false;
    }

    // 2. Dark Shadow: tighten by (alpha - 1)*(beta - 1)
    let mut dark_sys = project_without_col(&zeros, sys.num_vars, best_col);
    dark_sys.ineqs.reserve(lowers.len() * uppers.len());
    for l in &lowers {
        let alpha = l.a[best_col];
        for u in &uppers {
            let beta = -u.a[best_col];
            let gap = (alpha - 1) * (beta - 1);
            dark_sys.ineqs.push(combine_lu(l, u, best_col, gap));
        }
    }
    if solve_omega_sat(dark_sys, depth + 1, stats) {
        stats.dark_shadow_hits += 1;
        return true;
    }

    // 3. Gray Shadow (Omega Splintering):
    // Real shadow is SAT, Dark shadow is UNSAT -> enumerate finite integer slices
    // along every non-unit lower bound `l`: `0 <= l_expr <= floor(((alpha - 1)*(max_beta - 1) - 1) / max_beta)`
    // (Wait: more accurately, max over u of floor(((alpha - 1)(beta - 1) - 1) / beta) <= alpha - 2!)
    // Wait: check if max_alpha >= 2 and max_beta >= 2:
    // For each l in lowers with alpha > 1 (or if we iterate all lowers? Wait: if alpha == 1, gap == 0,
    // so dark shadow is only violated on pairs where alpha > 1 AND beta > 1!):
    for l in &lowers {
        let alpha = l.a[best_col];
        if alpha <= 1 {
            continue;
        }
        // Upper bound on t = l.a * x + l.c is max_u floor(((alpha - 1)(beta - 1) - 1) / beta)
        let mut max_t = 0i64;
        for u in &uppers {
            let beta = -u.a[best_col];
            if beta > 1 {
                let num = (alpha - 1) * (beta - 1) - 1;
                if num >= 0 {
                    let t_bound = num / beta;
                    if t_bound > max_t {
                        max_t = t_bound;
                    }
                }
            }
        }
        for t in 0..=max_t {
            let mut splinter = sys.clone();
            splinter.eqs.push(EqRow {
                a: l.a.clone(),
                c: l.c - t,
            });
            stats.gray_splinters += 1;
            if solve_omega_sat(splinter, depth + 1, stats) {
                return true;
            }
        }
    }

    false
}
