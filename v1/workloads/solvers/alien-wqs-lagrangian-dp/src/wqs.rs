use alloc::vec;
use alloc::vec::Vec;
use crate::cht::{Line, MonotoneCht};

#[derive(Clone, Copy, Debug)]
pub struct WqsResult {
    pub opt_cost: i64,
    pub opt_lambda: i64,
    pub min_cnt_at_opt: usize,
    pub max_cnt_at_opt: usize,
    pub iterations: u32,
}

/// Evaluates g(lambda) = min_{0 <= m <= n} (cost_of_m_segments + lambda * m)
/// returning (dp_val, min_cnt, max_cnt).
fn eval_quad_partition_dp(prefix: &[i64], lambda: i64) -> (i64, usize, usize) {
    let n = prefix.len() - 1;
    let mut cht_min = MonotoneCht::new(n + 1, true);
    let mut cht_max = MonotoneCht::new(n + 1, false);

    cht_min.add_line(Line { m: 0, b: 0, cnt: 0 });
    cht_max.add_line(Line { m: 0, b: 0, cnt: 0 });

    let mut dp_min_val = 0i64;
    let mut dp_min_cnt = 0usize;
    let mut dp_max_cnt = 0usize;

    for i in 1..=n {
        let s = prefix[i];
        let (qmin, cmin) = cht_min.query(s);
        let (qmax, cmax) = cht_max.query(s);
        let sq = s * s;
        dp_min_val = sq + lambda + qmin;
        let _dp_max_val = sq + lambda + qmax;
        dp_min_cnt = cmin + 1;
        dp_max_cnt = cmax + 1;

        let slope = -2 * s;
        let intercept = dp_min_val + sq;
        cht_min.add_line(Line {
            m: slope,
            b: intercept,
            cnt: dp_min_cnt,
        });
        cht_max.add_line(Line {
            m: slope,
            b: intercept,
            cnt: dp_max_cnt,
        });
    }

    (dp_min_val, dp_min_cnt, dp_max_cnt)
}

/// Solves exact k-partition with quadratic prefix sum cost cost(l, r) = (S[r] - S[l])^2
/// in O(n log C) using WQS / Aliens trick binary search with min/max count tie-breaking.
pub fn solve_quad_partition_wqs(weights: &[i64], k: usize) -> WqsResult {
    let n = weights.len();
    let mut prefix = Vec::with_capacity(n + 1);
    prefix.push(0i64);
    let mut acc = 0i64;
    for &w in weights {
        acc += w;
        prefix.push(acc);
    }

    let total_sq = acc * acc;
    let mut lo: i64 = 0;
    let mut hi: i64 = total_sq + 1;
    let mut iters: u32 = 0;

    let mut best_lambda = 0i64;
    let mut best_eval = (0i64, 0usize, 0usize);

    while lo <= hi {
        let mid = lo + ((hi - lo) >> 1);
        iters += 1;
        let (val, cmin, cmax) = eval_quad_partition_dp(&prefix, mid);
        if cmin <= k && k <= cmax {
            best_lambda = mid;
            best_eval = (val, cmin, cmax);
            break;
        }
        if cmax < k {
            // Penalty too high -> too few segments -> decrease lambda
            hi = mid - 1;
        } else {
            // cmin > k: Penalty too low -> too many segments -> increase lambda
            best_lambda = mid;
            best_eval = (val, cmin, cmax);
            lo = mid + 1;
        }
    }

    let opt_cost = best_eval.0 - (k as i64) * best_lambda;
    WqsResult {
        opt_cost,
        opt_lambda: best_lambda,
        min_cnt_at_opt: best_eval.1,
        max_cnt_at_opt: best_eval.2,
        iterations: iters,
    }
}

/// Exact O(n^2 * k) DP reference solver for cross-validation on small/medium instances.
pub fn solve_quad_partition_exact_2d(weights: &[i64], k: usize) -> i64 {
    let n = weights.len();
    let mut prefix = Vec::with_capacity(n + 1);
    prefix.push(0i64);
    for &w in weights {
        prefix.push(*prefix.last().unwrap() + w);
    }
    const INF: i64 = i64::MAX / 4;
    let mut prev = vec![INF; n + 1];
    let mut curr = vec![INF; n + 1];
    prev[0] = 0;

    for _seg in 1..=k {
        curr.fill(INF);
        for i in 1..=n {
            let mut best = INF;
            for j in 0..i {
                if prev[j] < INF {
                    let d = prefix[i] - prefix[j];
                    let cand = prev[j] + d * d;
                    if cand < best {
                        best = cand;
                    }
                }
            }
            curr[i] = best;
        }
        core::mem::swap(&mut prev, &mut curr);
    }
    prev[n]
}

/// O(1) 1D median cost for interval (j, i] in sorted array `x` with prefix sum `px`.
#[inline]
fn median_cost(px: &[i64], j: usize, i: usize) -> i64 {
    let l = j + 1;
    let r = i;
    let mid = (l + r) >> 1;
    let left_cnt = (mid - l + 1) as i64;
    let right_cnt = (r - mid) as i64;
    let med = px[mid] - px[mid - 1];
    let left_sum = px[mid] - px[l - 1];
    let right_sum = px[r] - px[mid];
    (med * left_cnt - left_sum) + (right_sum - med * right_cnt)
}

#[derive(Clone, Copy)]
struct Seg {
    j: usize,
    l: usize,
    r: usize,
}

fn eval_1d_kmedian_dp(px: &[i64], lambda: i64, prefer_min_cnt: bool) -> (i64, usize) {
    let n = px.len() - 1;
    let mut dp = vec![0i64; n + 1];
    let mut cnt = vec![0usize; n + 1];
    let mut dq: Vec<Seg> = Vec::with_capacity(n + 1);
    let mut head = 0usize;

    dq.push(Seg { j: 0, l: 1, r: n });

    for i in 1..=n {
        while head < dq.len() && dq[head].r < i {
            head += 1;
        }
        let j_opt = dq[head].j;
        dp[i] = dp[j_opt] + median_cost(px, j_opt, i) + lambda;
        cnt[i] = cnt[j_opt] + 1;

        if i == n {
            break;
        }

        let is_better = |j_new: usize, j_old: usize, pos: usize| -> bool {
            let v_new = dp[j_new] + median_cost(px, j_new, pos) + lambda;
            let v_old = dp[j_old] + median_cost(px, j_old, pos) + lambda;
            if v_new != v_old {
                v_new < v_old
            } else if prefer_min_cnt {
                cnt[j_new] < cnt[j_old]
            } else {
                cnt[j_new] > cnt[j_old]
            }
        };

        while dq.len() > head {
            let last = *dq.last().unwrap();
            let check_l = last.l.max(i + 1);
            if check_l <= last.r && is_better(i, last.j, check_l) {
                dq.pop();
            } else {
                break;
            }
        }

        if dq.len() == head {
            dq.push(Seg { j: i, l: i + 1, r: n });
        } else {
            let last = dq.last_mut().unwrap();
            let mut lo = last.l.max(i + 1);
            let mut hi = last.r;
            let mut split = last.r + 1;
            while lo <= hi {
                let mid = (lo + hi) >> 1;
                if is_better(i, last.j, mid) {
                    split = mid;
                    hi = mid - 1;
                } else {
                    lo = mid + 1;
                }
            }
            if split <= n {
                last.r = split - 1;
                dq.push(Seg {
                    j: i,
                    l: split,
                    r: n,
                });
            }
        }
    }

    (dp[n], cnt[n])
}

/// Solves 1D k-Median / Post-Office placement on sorted coordinates via WQS + O(n log n) Monge DP.
pub fn solve_kmedian_wqs(sorted_coords: &[i64], k: usize) -> WqsResult {
    let n = sorted_coords.len();
    let mut px = Vec::with_capacity(n + 1);
    px.push(0i64);
    let mut acc = 0i64;
    for &x in sorted_coords {
        acc += x;
        px.push(acc);
    }

    let max_cost = median_cost(&px, 0, n);
    let mut lo: i64 = 0;
    let mut hi: i64 = max_cost + 1;
    let mut best_lambda = 0i64;
    let mut best_val = 0i64;
    let mut best_cmin = 0usize;
    let mut best_cmax = 0usize;
    let mut iters: u32 = 0;

    while lo <= hi {
        let mid = lo + ((hi - lo) >> 1);
        iters += 1;
        let (v_min, c_min) = eval_1d_kmedian_dp(&px, mid, true);
        let (_v_max, c_max) = eval_1d_kmedian_dp(&px, mid, false);
        if c_min <= k && k <= c_max {
            best_lambda = mid;
            best_val = v_min;
            best_cmin = c_min;
            best_cmax = c_max;
            break;
        }
        if c_max < k {
            hi = mid - 1;
        } else {
            best_lambda = mid;
            best_val = v_min;
            best_cmin = c_min;
            best_cmax = c_max;
            lo = mid + 1;
        }
    }

    WqsResult {
        opt_cost: best_val - (k as i64) * best_lambda,
        opt_lambda: best_lambda,
        min_cnt_at_opt: best_cmin,
        max_cnt_at_opt: best_cmax,
        iterations: iters,
    }
}

pub fn solve_kmedian_exact_2d(sorted_coords: &[i64], k: usize) -> i64 {
    let n = sorted_coords.len();
    let mut px = Vec::with_capacity(n + 1);
    px.push(0i64);
    for &x in sorted_coords {
        px.push(*px.last().unwrap() + x);
    }
    const INF: i64 = i64::MAX / 4;
    let mut prev = vec![INF; n + 1];
    let mut curr = vec![INF; n + 1];
    prev[0] = 0;
    for _ in 1..=k {
        curr.fill(INF);
        for i in 1..=n {
            let mut best = INF;
            for j in 0..i {
                if prev[j] < INF {
                    let cand = prev[j] + median_cost(&px, j, i);
                    if cand < best {
                        best = cand;
                    }
                }
            }
            curr[i] = best;
        }
        core::mem::swap(&mut prev, &mut curr);
    }
    prev[n]
}

/// Solves max-profit at-most-k stock transactions in O(n log P) via WQS binary search
/// with exact count tie-breaking on collinear profit plateaus.
pub fn solve_stock_k_wqs(prices: &[i64], k: usize) -> WqsResult {
    let mut max_p = 0i64;
    for &p in prices {
        if p > max_p {
            max_p = p;
        }
    }

    let eval_dp = |fee: i64, prefer_min_cnt: bool| -> (i64, usize) {
        let mut cash = 0i64;
        let mut cash_cnt = 0usize;
        let mut hold = -prices[0];
        let mut hold_cnt = 0usize;

        for &p in &prices[1..] {
            // Transition cash -> cash OR hold + p - fee
            let sell_val = hold + p - fee;
            let sell_cnt = hold_cnt + 1;
            let (new_cash, new_cash_cnt) = if sell_val > cash
                || (sell_val == cash
                    && if prefer_min_cnt {
                        sell_cnt < cash_cnt
                    } else {
                        sell_cnt > cash_cnt
                    })
            {
                (sell_val, sell_cnt)
            } else {
                (cash, cash_cnt)
            };

            // Transition hold -> hold OR cash - p
            let buy_val = cash - p;
            let buy_cnt = cash_cnt;
            let (new_hold, new_hold_cnt) = if buy_val > hold
                || (buy_val == hold
                    && if prefer_min_cnt {
                        buy_cnt < hold_cnt
                    } else {
                        buy_cnt > hold_cnt
                    })
            {
                (buy_val, buy_cnt)
            } else {
                (hold, hold_cnt)
            };

            cash = new_cash;
            cash_cnt = new_cash_cnt;
            hold = new_hold;
            hold_cnt = new_hold_cnt;
        }
        (cash, cash_cnt)
    };

    let mut lo: i64 = 0;
    let mut hi: i64 = max_p + 1;
    let mut best_fee = 0i64;
    let mut best_profit = 0i64;
    let mut best_cmin = 0usize;
    let mut best_cmax = 0usize;
    let mut iters: u32 = 0;

    while lo <= hi {
        let mid = lo + ((hi - lo) >> 1);
        iters += 1;
        let (v_min, c_min) = eval_dp(mid, true);
        let (_v_max, c_max) = eval_dp(mid, false);
        if c_min <= k && k <= c_max {
            best_fee = mid;
            best_profit = v_min + (k as i64) * mid;
            best_cmin = c_min;
            best_cmax = c_max;
            break;
        }
        if c_max < k {
            // Fee too high -> too few trades -> decrease fee
            hi = mid - 1;
        } else {
            // c_min > k -> fee too low -> increase fee
            best_fee = mid;
            best_profit = v_min + (k as i64) * mid;
            best_cmin = c_min;
            best_cmax = c_max;
            lo = mid + 1;
        }
    }

    WqsResult {
        opt_cost: best_profit,
        opt_lambda: best_fee,
        min_cnt_at_opt: best_cmin,
        max_cnt_at_opt: best_cmax,
        iterations: iters,
    }
}
