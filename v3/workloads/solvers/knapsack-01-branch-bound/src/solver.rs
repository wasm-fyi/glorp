use crate::corpus::Item;
use smallvec::SmallVec;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

#[derive(Clone, Debug)]
pub struct KnapsackSolution {
    pub best_profit: i64,
    pub total_weight: i64,
    pub dantzig_ub: i64,
    pub martello_toth_u2: i64,
    pub core_dp_profit: i64,
    pub nodes_explored: u64,
    pub pruned_by_u2: u64,
    pub chosen_ids: Vec<u32>,
}

/// Sort items in decreasing profit/weight efficiency order via exact cross-multiplication.
pub fn sort_by_efficiency(items: &[Item]) -> Vec<Item> {
    let mut sorted = items.to_vec();
    sorted.sort_by(|a, b| {
        let lhs = (a.profit as i128) * (b.weight as i128);
        let rhs = (b.profit as i128) * (a.weight as i128);
        rhs.cmp(&lhs)
            .then_with(|| a.weight.cmp(&b.weight))
            .then_with(|| a.id.cmp(&b.id))
    });
    sorted
}

/// Compute Dantzig fractional upper bound U1, Martello-Toth tighter upper bound U2,
/// and the break-item index `b` + greedy prefix solution.
pub fn compute_bounds(sorted: &[Item], cap: i64) -> (i64, i64, usize, i64, i64) {
    let n = sorted.len();
    let mut w_sum = 0i64;
    let mut p_sum = 0i64;
    let mut b = n;

    for (i, it) in sorted.iter().enumerate() {
        if w_sum + it.weight <= cap {
            w_sum += it.weight;
            p_sum += it.profit;
        } else {
            b = i;
            break;
        }
    }

    if b == n {
        return (p_sum, p_sum, n, p_sum, w_sum);
    }

    let c_bar = cap - w_sum;
    let pb = sorted[b].profit as i128;
    let wb = sorted[b].weight as i128;
    let u1 = p_sum + ((c_bar as i128 * pb) / wb) as i64;

    // Martello-Toth U2 bound: max(floor(p_sum + c_bar * p_{b+1}/w_{b+1}),
    //                             floor(p_sum + p_b - (w_b - c_bar) * p_{b-1}/w_{b-1}))
    let term_a = if b + 1 < n {
        let p_next = sorted[b + 1].profit as i128;
        let w_next = sorted[b + 1].weight as i128;
        p_sum + ((c_bar as i128 * p_next) / w_next) as i64
    } else {
        p_sum
    };

    let term_b = if b > 0 {
        let p_prev = sorted[b - 1].profit as i128;
        let w_prev = sorted[b - 1].weight as i128;
        let deficit = (sorted[b].weight - c_bar) as i128;
        let ceil_loss = (deficit * p_prev + w_prev - 1) / w_prev;
        p_sum + sorted[b].profit - ceil_loss as i64
    } else {
        p_sum
    };

    let u2 = term_a.max(term_b).min(u1);
    (u1, u2, b, p_sum, w_sum)
}

/// Relaxed-SIMD vectorized 0-1 DP transition: dst[k] = max(dst[k], src[k] + profit)
/// using Wasm 3.0 `i32x4_relaxed_laneselect`.
#[inline]
fn dp_relax_max_slice(dst: &mut [i32], src: &[i32], profit: i32) {
    let n = dst.len().min(src.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vp = i32x4_splat(profit);
        let mut i = 0;
        let pd = dst.as_mut_ptr();
        let ps = src.as_ptr();
        while i + 4 <= n {
            let vd = v128_load(pd.add(i) as *const v128);
            let vs = v128_load(ps.add(i) as *const v128);
            let vcand = i32x4_add(vs, vp);
            let mask = i32x4_gt(vcand, vd);
            let vbest = i32x4_relaxed_laneselect(vcand, vd, mask);
            v128_store(pd.add(i) as *mut v128, vbest);
            i += 4;
        }
        while i < n {
            let cand = *ps.add(i) + profit;
            if cand > *pd.add(i) {
                *pd.add(i) = cand;
            }
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            let cand = src[i] + profit;
            if cand > dst[i] {
                dst[i] = cand;
            }
        }
    }
}

/// Combo-style Core DP around break item `b`:
/// Fixes prefix [0..lo) inside the knapsack, leaves suffix [hi..n) out, and solves
/// the core window [lo..hi) exactly using relaxed-SIMD 1D DP with a bounded capacity window.
fn solve_core_dp(sorted: &[Item], cap: i64, b: usize) -> (i64, Vec<u8>) {
    let n = sorted.len();
    if b >= n {
        return (sorted.iter().map(|x| x.profit).sum(), vec![1u8; n]);
    }
    let half = 14usize;
    let lo = b.saturating_sub(half);
    let hi = (b + half + 1).min(n);

    let mut fixed_w = 0i64;
    let mut fixed_p = 0i64;
    for it in &sorted[..lo] {
        fixed_w += it.weight;
        fixed_p += it.profit;
    }
    let rem_cap = (cap - fixed_w).max(0) as usize;
    let core_len = hi - lo;

    // Limit DP table size while keeping core exact for practical core windows
    if rem_cap <= 16384 && core_len > 0 {
        let stride = rem_cap + 1;
        let mut dp = vec![0i32; stride];
        let mut prev = vec![0i32; stride];
        // Track choice bits per item in core for reconstruction
        let mut choice = vec![0u8; core_len * stride];

        for (ci, it) in sorted[lo..hi].iter().enumerate() {
            let w = it.weight as usize;
            let p = it.profit as i32;
            if w > rem_cap {
                continue;
            }
            prev.copy_from_slice(&dp);
            dp_relax_max_slice(&mut dp[w..], &prev[..stride - w], p);
            let row_off = ci * stride;
            for c in w..=rem_cap {
                if prev[c - w] + p > prev[c] && dp[c] == prev[c - w] + p {
                    choice[row_off + c] = 1;
                }
            }
        }

        let mut x = vec![0u8; n];
        for v in &mut x[..lo] {
            *v = 1;
        }
        let mut c = rem_cap;
        for ci in (0..core_len).rev() {
            if choice[ci * stride + c] == 1 {
                x[lo + ci] = 1;
                c -= sorted[lo + ci].weight as usize;
            }
        }
        return (fixed_p + dp[rem_cap] as i64, x);
    }

    // Fallback greedy completion around break item
    let mut x = vec![0u8; n];
    let mut cur_w = 0i64;
    let mut cur_p = 0i64;
    for (i, it) in sorted.iter().enumerate() {
        if cur_w + it.weight <= cap {
            cur_w += it.weight;
            cur_p += it.profit;
            x[i] = 1;
        }
    }
    (cur_p, x)
}

/// Exact O(n * C) DP verifier for small instances (N <= 40) to cross-check B&B optimality.
pub fn exact_dp_verify(items: &[Item], cap: i64) -> i64 {
    let cmax = cap as usize;
    let mut dp = vec![0i32; cmax + 1];
    let mut prev = vec![0i32; cmax + 1];
    for it in items {
        let w = it.weight as usize;
        let p = it.profit as i32;
        if w <= cmax {
            prev.copy_from_slice(&dp);
            dp_relax_max_slice(&mut dp[w..], &prev[..cmax + 1 - w], p);
        }
    }
    dp[cmax] as i64
}

struct BnBState<'a> {
    sorted: &'a [Item],
    suffix_min_w: &'a [i64],
    best_p: i64,
    best_x: Vec<u8>,
    cur_x: Vec<u8>,
    nodes: u64,
    pruned_u2: u64,
    node_budget: u64,
}

impl<'a> BnBState<'a> {
    /// Martello-Toth U2 fractional upper bound from current recursion depth `idx`
    /// with current profit `p` and remaining capacity `rem`.
    #[inline]
    fn upper_bound_u2(&self, idx: usize, p: i64, rem: i64) -> i64 {
        let n = self.sorted.len();
        let mut w_acc = 0i64;
        let mut p_acc = p;
        let mut b = n;
        for i in idx..n {
            let it = self.sorted[i];
            if w_acc + it.weight <= rem {
                w_acc += it.weight;
                p_acc += it.profit;
            } else {
                b = i;
                break;
            }
        }
        if b == n {
            return p_acc;
        }
        let c_bar = rem - w_acc;
        let pb = self.sorted[b].profit as i128;
        let wb = self.sorted[b].weight as i128;
        let u1 = p_acc + ((c_bar as i128 * pb) / wb) as i64;

        let term_a = if b + 1 < n {
            let pn = self.sorted[b + 1].profit as i128;
            let wn = self.sorted[b + 1].weight as i128;
            p_acc + ((c_bar as i128 * pn) / wn) as i64
        } else {
            p_acc
        };
        let term_b = if b > idx {
            let pp = self.sorted[b - 1].profit as i128;
            let wp = self.sorted[b - 1].weight as i128;
            let def = (self.sorted[b].weight - c_bar) as i128;
            let loss = (def * pp + wp - 1) / wp;
            p_acc + self.sorted[b].profit - loss as i64
        } else {
            p_acc
        };
        term_a.max(term_b).min(u1)
    }

    fn dfs(&mut self, idx: usize, cur_p: i64, rem_cap: i64) {
        if self.nodes >= self.node_budget {
            return;
        }
        self.nodes += 1;

        if cur_p > self.best_p {
            self.best_p = cur_p;
            self.best_x.copy_from_slice(&self.cur_x);
        }

        if idx >= self.sorted.len() || rem_cap < self.suffix_min_w[idx] {
            return;
        }

        let ub = self.upper_bound_u2(idx, cur_p, rem_cap);
        if ub <= self.best_p {
            self.pruned_u2 += 1;
            return;
        }

        let it = self.sorted[idx];
        // Branch 1: take item `idx` if it fits
        if it.weight <= rem_cap {
            self.cur_x[idx] = 1;
            self.dfs(idx + 1, cur_p + it.profit, rem_cap - it.weight);
            self.cur_x[idx] = 0;
        }

        // Branch 2: skip item `idx` (re-check bound after skipping)
        if idx + 1 < self.sorted.len() {
            let ub_skip = self.upper_bound_u2(idx + 1, cur_p, rem_cap);
            if ub_skip > self.best_p {
                self.dfs(idx + 1, cur_p, rem_cap);
            } else {
                self.pruned_u2 += 1;
            }
        }
    }
}

pub fn solve_knapsack_mt(items: &[Item], cap: i64) -> KnapsackSolution {
    let sorted = sort_by_efficiency(items);
    let n = sorted.len();
    let (u1, u2, break_idx, greedy_p, _greedy_w) = compute_bounds(&sorted, cap);
    let (core_p, core_x) = solve_core_dp(&sorted, cap, break_idx);

    let mut suffix_min_w = vec![i64::MAX; n + 1];
    for i in (0..n).rev() {
        suffix_min_w[i] = sorted[i].weight.min(suffix_min_w[i + 1]);
    }

    let init_best_p = core_p.max(greedy_p);
    let init_best_x = if core_p >= greedy_p {
        core_x
    } else {
        let mut gx = vec![0u8; n];
        for v in &mut gx[..break_idx] {
            *v = 1;
        }
        gx
    };

    let mut state = BnBState {
        sorted: &sorted,
        suffix_min_w: &suffix_min_w,
        best_p: init_best_p,
        best_x: init_best_x,
        cur_x: vec![0u8; n],
        nodes: 0,
        pruned_u2: 0,
        node_budget: if n <= 40 { 2_000_000 } else { 180_000 },
    };

    if state.best_p < u2 {
        state.dfs(0, 0, cap);
    }

    let mut chosen_ids: SmallVec<[u32; 64]> = SmallVec::new();
    let mut total_w = 0i64;
    let mut check_p = 0i64;
    for (i, &take) in state.best_x.iter().enumerate() {
        if take == 1 {
            chosen_ids.push(sorted[i].id);
            total_w += sorted[i].weight;
            check_p += sorted[i].profit;
        }
    }
    chosen_ids.sort_unstable();

    if total_w > cap || check_p != state.best_p {
        core::arch::wasm32::unreachable();
    }

    KnapsackSolution {
        best_profit: state.best_p,
        total_weight: total_w,
        dantzig_ub: u1,
        martello_toth_u2: u2,
        core_dp_profit: core_p,
        nodes_explored: state.nodes,
        pruned_by_u2: state.pruned_u2,
        chosen_ids: chosen_ids.into_vec(),
    }
}
