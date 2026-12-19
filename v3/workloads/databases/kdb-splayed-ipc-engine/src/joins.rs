// Vectorized Temporal Joins: Asof Join (`aj`) via Tail-Call Seek + Window Join (`wj`) via Relaxed-SIMD

use core::arch::wasm32::*;
use crate::splayed::{QuoteTable, TradeTable, NUM_SYMS};

#[link(wasm_import_module = "kdb_rt")]
extern "C" {
    fn aj_tail_asof_idx(ts_ptr: *const i64, start: u32, end: u32, target: i64) -> i32;
}

pub struct AjResult {
    pub matched: u64,
    pub unmatched: u64,
    pub spread_bps_sum: i64,
    pub vwap_cents_sum: i64,
    pub exact_invariant_ok: bool,
}

// Kdb+ `aj[`sym`time; trade; quote]`
pub fn execute_asof_join(trades: &TradeTable, quotes: &QuoteTable) -> AjResult {
    let mut matched = 0u64;
    let mut unmatched = 0u64;
    let mut spread_bps_sum = 0i64;
    let mut vwap_cents_sum = 0i64;
    let mut ok = true;

    let q_ts_ptr = quotes.time.as_ptr();

    for sym in 0..NUM_SYMS {
        let t_start = trades.parted_sym.starts[sym];
        let t_end = trades.parted_sym.ends[sym];
        let q_start = quotes.parted_sym.starts[sym];
        let q_end = quotes.parted_sym.ends[sym];
        if t_start == u32::MAX {
            continue;
        }
        if q_start == u32::MAX {
            unmatched += (t_end - t_start) as u64;
            continue;
        }

        // Monotonic cursor optimization + Wasm tail-call binary search verification
        let mut cursor = q_start;
        for ti in (t_start as usize)..(t_end as usize) {
            let t_ns = trades.time[ti];
            let qi = unsafe { aj_tail_asof_idx(q_ts_ptr, cursor, q_end, t_ns) };
            if qi >= (q_start as i32) {
                let idx = qi as usize;
                if quotes.time[idx] > t_ns {
                    ok = false;
                }
                if idx + 1 < (q_end as usize) && quotes.time[idx + 1] <= t_ns {
                    ok = false;
                }
                cursor = qi as u32;
                let bid = quotes.bid[idx];
                let ask = quotes.ask[idx];
                let mid = 0.5 * (bid + ask);
                let spread_bps = (((ask - bid) / mid) * 10000.0) as i64;
                spread_bps_sum += spread_bps;
                vwap_cents_sum += ((trades.price[ti] as f64) * (trades.size[ti] as f64) * 100.0) as i64;
                matched += 1;
            } else {
                unmatched += 1;
            }
        }
    }

    AjResult {
        matched,
        unmatched,
        spread_bps_sum,
        vwap_cents_sum,
        exact_invariant_ok: ok,
    }
}

pub struct WjResult {
    pub total_windows: u64,
    pub total_quote_hits: u64,
    pub sum_mid_cents: i64,
    pub sum_depth_imbalance: i64,
}

// Kdb+ `wj[w; `sym`time; trade; (quote; (min;`bid); (max;`ask); (avg;`mid))]`
pub fn execute_window_join(
    trades: &TradeTable,
    quotes: &QuoteTable,
    w_before_ns: i64,
    w_after_ns: i64,
) -> WjResult {
    let mut total_windows = 0u64;
    let mut total_quote_hits = 0u64;
    let mut sum_mid_cents = 0i64;
    let mut sum_depth_imbalance = 0i64;

    let v_half = f32x4_splat(0.5);
    let v_zero_i = i32x4_splat(0);

    for sym in 0..NUM_SYMS {
        let t_start = trades.parted_sym.starts[sym];
        let t_end = trades.parted_sym.ends[sym];
        let q_start = quotes.parted_sym.starts[sym];
        let q_end = quotes.parted_sym.ends[sym];
        if t_start == u32::MAX || q_start == u32::MAX {
            continue;
        }

        let mut win_lo = q_start as usize;
        let mut win_hi = q_start as usize;
        let q_end_u = q_end as usize;

        for ti in (t_start as usize)..(t_end as usize) {
            let t_ns = trades.time[ti];
            let lo_ns = t_ns - w_before_ns;
            let hi_ns = t_ns + w_after_ns;

            while win_lo < q_end_u && quotes.time[win_lo] < lo_ns {
                win_lo += 1;
            }
            if win_hi < win_lo {
                win_hi = win_lo;
            }
            while win_hi < q_end_u && quotes.time[win_hi] <= hi_ns {
                win_hi += 1;
            }

            let count = win_hi - win_lo;
            total_windows += 1;
            total_quote_hits += count as u64;
            if count == 0 {
                continue;
            }

            // Relaxed-SIMD vectorized accumulation over [win_lo, win_hi)
            let mut v_mid_sum = f32x4_splat(0.0);
            let mut v_imb_sum = i32x4_splat(0);
            let mut qi = win_lo;

            while qi + 4 <= win_hi {
                unsafe {
                    let vb = v128_load(quotes.bid.as_ptr().add(qi) as *const v128);
                    let va = v128_load(quotes.ask.as_ptr().add(qi) as *const v128);
                    let vbs = v128_load(quotes.bsize.as_ptr().add(qi) as *const v128);
                    let vas = v128_load(quotes.asize.as_ptr().add(qi) as *const v128);

                    // mid_sum += 0.5 * bid + 0.5 * ask via relaxed FMA
                    let p1 = f32x4_relaxed_madd(vb, v_half, v_mid_sum);
                    v_mid_sum = f32x4_relaxed_madd(va, v_half, p1);

                    // Positive imbalance clamped with relaxed_laneselect
                    let diff = i32x4_sub(vbs, vas);
                    let pos_mask = i32x4_gt(diff, v_zero_i);
                    let clamped = i32x4_relaxed_laneselect(diff, v_zero_i, pos_mask);
                    v_imb_sum = i32x4_add(v_imb_sum, clamped);
                }
                qi += 4;
            }

            let mut mid_sum = f32x4_extract_lane::<0>(v_mid_sum)
                + f32x4_extract_lane::<1>(v_mid_sum)
                + f32x4_extract_lane::<2>(v_mid_sum)
                + f32x4_extract_lane::<3>(v_mid_sum);
            let mut imb_sum = i32x4_extract_lane::<0>(v_imb_sum) as i64
                + i32x4_extract_lane::<1>(v_imb_sum) as i64
                + i32x4_extract_lane::<2>(v_imb_sum) as i64
                + i32x4_extract_lane::<3>(v_imb_sum) as i64;

            while qi < win_hi {
                mid_sum += 0.5 * (quotes.bid[qi] + quotes.ask[qi]);
                let d = quotes.bsize[qi] - quotes.asize[qi];
                if d > 0 {
                    imb_sum += d as i64;
                }
                qi += 1;
            }

            let avg_mid = mid_sum / (count as f32);
            sum_mid_cents += (avg_mid * 100.0) as i64;
            sum_depth_imbalance += imb_sum;
        }
    }

    WjResult {
        total_windows,
        total_quote_hits,
        sum_mid_cents,
        sum_depth_imbalance,
    }
}
