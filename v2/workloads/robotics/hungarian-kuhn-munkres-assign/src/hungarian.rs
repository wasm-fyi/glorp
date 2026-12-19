use core::arch::wasm32::*;

const INF: i64 = i64::MAX / 4;

pub struct AssignmentResult {
    pub assign_col_for_row: Vec<usize>,
    pub total_cost: i64,
    pub dual_sum: i64,
}

/// Exact O(n^3) Kuhn-Munkres (Hungarian) algorithm with 1-indexed dual potentials
/// and shortest augmenting path search (Jonker-Volgenant / Tarjan formulation).
pub fn solve_kuhn_munkres(cost: &[i64], n: usize) -> AssignmentResult {
    let stride = n + 1;
    let mut u = vec![0i64; stride];
    let mut v = vec![0i64; stride];
    let mut p = vec![0usize; stride];
    let mut way = vec![0usize; stride];

    let mut minv = vec![INF; stride];
    let mut used = vec![false; stride];

    for i in 1..=n {
        p[0] = i;
        let mut j0: usize = 0;

        // Reset minv and used using bulk-memory operations
        minv.fill(INF);
        used.fill(false);

        loop {
            used[j0] = true;
            let i0 = p[j0];
            let mut delta = INF;
            let mut j1: usize = 0;

            let row_base = (i0 - 1) * n;
            let ui0 = u[i0];

            for j in 1..=n {
                if !used[j] {
                    let cur = cost[row_base + (j - 1)] - ui0 - v[j];
                    if cur < minv[j] {
                        minv[j] = cur;
                        way[j] = j0;
                    }
                    if minv[j] < delta {
                        delta = minv[j];
                        j1 = j;
                    }
                }
            }

            // Dual potential & slack update (SIMD128 over 2xi64 lanes)
            let v_delta = i64x2_splat(delta);
            let mut j = 0usize;
            while j + 2 <= stride {
                if used[j] && used[j + 1] {
                    let pv0 = p[j];
                    let pv1 = p[j + 1];
                    u[pv0] += delta;
                    u[pv1] += delta;
                    unsafe {
                        let vv = v128_load(v[j..].as_ptr() as *const v128);
                        v128_store(v[j..].as_mut_ptr() as *mut v128, i64x2_sub(vv, v_delta));
                    }
                } else {
                    for k in j..j + 2 {
                        if used[k] {
                            u[p[k]] += delta;
                            v[k] -= delta;
                        } else {
                            minv[k] -= delta;
                        }
                    }
                }
                j += 2;
            }
            while j < stride {
                if used[j] {
                    u[p[j]] += delta;
                    v[j] -= delta;
                } else {
                    minv[j] -= delta;
                }
                j += 1;
            }

            j0 = j1;
            if p[j0] == 0 {
                break;
            }
        }

        loop {
            let j1 = way[j0];
            p[j0] = p[j1];
            j0 = j1;
            if j0 == 0 {
                break;
            }
        }
    }

    let mut assign_col_for_row = vec![0usize; n];
    for j in 1..=n {
        if p[j] > 0 {
            assign_col_for_row[p[j] - 1] = j - 1;
        }
    }

    let mut total_cost: i64 = 0;
    for (r, &c) in assign_col_for_row.iter().enumerate() {
        total_cost += cost[r * n + c];
    }
    let dual_sum: i64 = u[1..=n].iter().sum::<i64>() + v[1..=n].iter().sum::<i64>();

    AssignmentResult {
        assign_col_for_row,
        total_cost,
        dual_sum,
    }
}
