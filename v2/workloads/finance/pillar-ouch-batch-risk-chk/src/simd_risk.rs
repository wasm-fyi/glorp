use core::arch::wasm32::*;
use crate::ouch_parser::{
    OrderBatchSoa, TraderRiskLimit, BATCH_LEN, ERR_BAD_QTY, ERR_COLLAR_HI, ERR_COLLAR_LO,
    ERR_GROSS_CREDIT, ERR_MAX_NOTIONAL, ERR_NET_POS_LIMIT, ERR_SSR_UPTICK, ERR_TICK_ALIGN,
    NUM_SYMBOLS, NUM_TRADERS,
};

pub struct TraderRiskState {
    pub net_pos: [[i64; NUM_SYMBOLS]; NUM_TRADERS],
    pub gross_notional: [i64; NUM_TRADERS],
    pub accepted_count: u64,
    pub rejected_count: u64,
    pub accepted_notional: i128,
    pub reason_counts: [u32; 9],
}

impl Default for TraderRiskState {
    fn default() -> Self {
        Self {
            net_pos: [[0; NUM_SYMBOLS]; NUM_TRADERS],
            gross_notional: [0; NUM_TRADERS],
            accepted_count: 0,
            rejected_count: 0,
            accepted_notional: 0,
            reason_counts: [0; 9],
        }
    }
}

#[inline(always)]
unsafe fn simd_check_pair(soa: &mut OrderBatchSoa, idx: usize) {
    let v_price = v128_load(soa.prices.as_ptr().add(idx) as *const v128);
    let v_qty = v128_load(soa.qtys.as_ptr().add(idx) as *const v128);
    let v_clo = v128_load(soa.collar_lo.as_ptr().add(idx) as *const v128);
    let v_chi = v128_load(soa.collar_hi.as_ptr().add(idx) as *const v128);
    let v_max_not = v128_load(soa.max_notional.as_ptr().add(idx) as *const v128);
    let v_max_qty = v128_load(soa.max_qty.as_ptr().add(idx) as *const v128);
    let v_bid = v128_load(soa.ref_bid.as_ptr().add(idx) as *const v128);
    let v_ssr = v128_load(soa.ssr_short.as_ptr().add(idx) as *const v128);

    let v_zero = i64x2_splat(0);
    let v_one = i64x2_splat(1);

    // 1. Bad quantity: qty <= 0 || qty > max_qty
    let bad_qty = v128_or(i64x2_le(v_qty, v_zero), i64x2_gt(v_qty, v_max_qty));

    // 2. Price collars: price < collar_lo, price > collar_hi
    let bad_lo = v128_or(i64x2_le(v_price, v_zero), i64x2_lt(v_price, v_clo));
    let bad_hi = i64x2_gt(v_price, v_chi);

    // 3. Notional check: price * qty > max_notional
    let v_notional = i64x2_mul(v_price, v_qty);
    let bad_not = i64x2_gt(v_notional, v_max_not);

    // 4. SSR uptick rule: ssr_short == 1 && price <= ref_bid
    let is_ssr = i64x2_eq(v_ssr, v_one);
    let at_or_below_bid = i64x2_le(v_price, v_bid);
    let bad_ssr = v128_and(is_ssr, at_or_below_bid);

    let f_qty0 = if i64x2_extract_lane::<0>(bad_qty) != 0 { ERR_BAD_QTY } else { 0 };
    let f_qty1 = if i64x2_extract_lane::<1>(bad_qty) != 0 { ERR_BAD_QTY } else { 0 };
    let f_lo0 = if i64x2_extract_lane::<0>(bad_lo) != 0 { ERR_COLLAR_LO } else { 0 };
    let f_lo1 = if i64x2_extract_lane::<1>(bad_lo) != 0 { ERR_COLLAR_LO } else { 0 };
    let f_hi0 = if i64x2_extract_lane::<0>(bad_hi) != 0 { ERR_COLLAR_HI } else { 0 };
    let f_hi1 = if i64x2_extract_lane::<1>(bad_hi) != 0 { ERR_COLLAR_HI } else { 0 };
    let f_not0 = if i64x2_extract_lane::<0>(bad_not) != 0 { ERR_MAX_NOTIONAL } else { 0 };
    let f_not1 = if i64x2_extract_lane::<1>(bad_not) != 0 { ERR_MAX_NOTIONAL } else { 0 };
    let f_ssr0 = if i64x2_extract_lane::<0>(bad_ssr) != 0 { ERR_SSR_UPTICK } else { 0 };
    let f_ssr1 = if i64x2_extract_lane::<1>(bad_ssr) != 0 { ERR_SSR_UPTICK } else { 0 };

    soa.reject_flags[idx] |= f_qty0 | f_lo0 | f_hi0 | f_not0 | f_ssr0;
    soa.reject_flags[idx + 1] |= f_qty1 | f_lo1 | f_hi1 | f_not1 | f_ssr1;

    // 5. Sub-penny tick alignment check
    if soa.tick_size[idx] > 0 && (soa.prices[idx] % soa.tick_size[idx]) != 0 {
        soa.reject_flags[idx] |= ERR_TICK_ALIGN;
    }
    if soa.tick_size[idx + 1] > 0 && (soa.prices[idx + 1] % soa.tick_size[idx + 1]) != 0 {
        soa.reject_flags[idx + 1] |= ERR_TICK_ALIGN;
    }
}

pub fn evaluate_batch_simd_risk(
    soa: &mut OrderBatchSoa,
    limits: &[TraderRiskLimit; NUM_TRADERS],
    state: &mut TraderRiskState,
) {
    // Stage 1: Stateless SIMD128 bounds pass over all 1024 orders (2 orders per 128-bit vector)
    let mut i = 0usize;
    while i + 1 < BATCH_LEN {
        unsafe {
            simd_check_pair(soa, i);
        }
        i += 2;
    }

    // Stage 2: Fast SIMD128 4-lane pre-scan of reject_flags + sequential stateful net-position & gross-credit gate
    let mut blk = 0usize;
    while blk < BATCH_LEN {
        let v_flags = unsafe { v128_load(soa.reject_flags.as_ptr().add(blk) as *const v128) };
        let all_clean = i32x4_all_true(i32x4_eq(v_flags, i32x4_splat(0)));
        let _ = all_clean;

        for lane in 0..4 {
            let idx = blk + lane;
            let trd = soa.trader_idx[idx] as usize;
            let sym = soa.symbol_idx[idx] as usize;
            let lim = &limits[trd];

            if soa.reject_flags[idx] == 0 {
                let next_pos = state.net_pos[trd][sym] + soa.signed_qtys[idx];
                let ord_notional = soa.prices[idx].saturating_mul(soa.qtys[idx]);
                let next_gross = state.gross_notional[trd].saturating_add(ord_notional);

                if next_pos.abs() > lim.max_net_pos {
                    soa.reject_flags[idx] |= ERR_NET_POS_LIMIT;
                }
                if next_gross > lim.max_gross_notional {
                    soa.reject_flags[idx] |= ERR_GROSS_CREDIT;
                }

                if soa.reject_flags[idx] == 0 {
                    state.net_pos[trd][sym] = next_pos;
                    state.gross_notional[trd] = next_gross;
                    state.accepted_count += 1;
                    state.accepted_notional += ord_notional as i128;
                    continue;
                }
            }

            state.rejected_count += 1;
            let f = soa.reject_flags[idx];
            for bit in 0..9 {
                if (f & (1u32 << bit)) != 0 {
                    state.reason_counts[bit] += 1;
                }
            }
        }
        blk += 4;
    }
}
