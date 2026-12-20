use crate::clearing::{
    compute_cross_health, position_notional, position_upnl, Account, MarginMode, MarketState,
    MAX_ACCOUNTS, MAX_POSITIONS_PER_ACCT,
};
use crate::tiers::{
    lookup_tier_idx, maintenance_margin_for_notional, BPS_SCALE, MARKETS, NUM_COLLATERAL,
    NUM_MARKETS, PRICE_SCALE,
};
use xxhash_rust::xxh64::Xxh64;

pub struct ClearinghouseStats {
    pub insurance_fund: i128,
    pub total_liq_notional: i128,
    pub total_liq_fees: i128,
    pub total_bad_debt: i128,
    pub partial_liqs: u32,
    pub full_liqs: u32,
    pub adl_events: u32,
}

/// Computes market-impact slippage in bps for liquidating `close_notional`.
#[inline]
fn liquidation_slippage_bps(market_id: usize, close_notional: i128) -> i64 {
    let depth = MARKETS[market_id].book_depth_usd;
    // linear + quadratic depth impact capped at 450 bps (4.5%)
    let ratio_bps = (close_notional * 1_000) / depth;
    let slip = 8 + ratio_bps + (ratio_bps * ratio_bps) / 400;
    if slip > 450 {
        450
    } else {
        slip as i64
    }
}

/// Executes isolated-margin liquidations for all underwater isolated positions on an account.
fn liquidate_isolated_positions(
    acct: &mut Account,
    markets: &[MarketState; NUM_MARKETS],
    stats: &mut ClearinghouseStats,
    hasher: &mut Xxh64,
) {
    let mut p = 0;
    while p < MAX_POSITIONS_PER_ACCT {
        if acct.positions[p].active
            && acct.positions[p].size != 0
            && acct.positions[p].mode == MarginMode::Isolated
        {
            let mid = acct.positions[p].market_id as usize;
            let mark = markets[mid].mark_price;
            let upnl = position_upnl(&acct.positions[p], mark);
            let iso_eq = acct.positions[p].isolated_margin + upnl;
            let notional = position_notional(acct.positions[p].size, mark);
            let (mm, tier_idx) =
                maintenance_margin_for_notional(mid, notional, markets[mid].vol_mult_bps);

            if iso_eq < mm {
                // Attempt partial liquidation if tier > 0 and iso_eq > mm/2
                let mut close_frac_bps: i128 = BPS_SCALE;
                if tier_idx > 0 && iso_eq > (mm / 2) {
                    let prev_bound = MARKETS[mid].tiers[tier_idx - 1].max_notional;
                    let target_close = notional - prev_bound;
                    if target_close > 0 && target_close < notional {
                        close_frac_bps = (target_close * BPS_SCALE) / notional;
                        if close_frac_bps < 2500 {
                            close_frac_bps = 2500;
                        }
                    }
                }

                let old_size = acct.positions[p].size;
                let close_size = (((old_size as i128) * close_frac_bps) / BPS_SCALE) as i64;
                let close_size = if close_size == 0 { old_size } else { close_size };
                let close_notional = position_notional(close_size, mark);
                let slip_bps = liquidation_slippage_bps(mid, close_notional);

                // Long sells lower, short buys higher
                let exec_price = if old_size > 0 {
                    (mark as i128 * (BPS_SCALE - slip_bps as i128)) / BPS_SCALE
                } else {
                    (mark as i128 * (BPS_SCALE + slip_bps as i128)) / BPS_SCALE
                } as i64;

                let realized = ((close_size as i128)
                    * ((exec_price as i128) - (acct.positions[p].entry_price as i128)))
                    / (PRICE_SCALE as i128);
                let fee = (close_notional * (MARKETS[mid].liq_fee_bps as i128)) / BPS_SCALE;
                let ins_share = fee / 2;

                acct.positions[p].isolated_margin += realized - fee;
                acct.positions[p].size -= close_size;
                acct.realized_pnl += realized - fee;
                stats.total_liq_notional += close_notional;
                stats.total_liq_fees += fee;
                stats.insurance_fund += ins_share;

                if acct.positions[p].size == 0 {
                    acct.positions[p].active = false;
                    acct.liq_count += 1;
                    stats.full_liqs += 1;
                    if acct.positions[p].isolated_margin < 0 {
                        let bd = -acct.positions[p].isolated_margin;
                        stats.total_bad_debt += bd;
                        if stats.insurance_fund >= bd {
                            stats.insurance_fund -= bd;
                        } else {
                            acct.adl_hits += 1;
                            stats.adl_events += 1;
                            stats.insurance_fund = 0;
                        }
                    } else {
                        // Return leftover isolated margin to USDC wallet
                        acct.collateral[0] += acct.positions[p].isolated_margin;
                    }
                    acct.positions[p].isolated_margin = 0;
                } else {
                    acct.partial_liq_count += 1;
                    stats.partial_liqs += 1;
                }

                hasher.update(&acct.id.to_le_bytes());
                hasher.update(&[mid as u8, 1]);
                hasher.update(&(close_notional as i64).to_le_bytes());
            }
        }
        p += 1;
    }
}

/// Runs the cross-margin liquidation waterfall on a single account until healthy or flattened.
fn liquidate_cross_account(
    acct: &mut Account,
    markets: &[MarketState; NUM_MARKETS],
    collateral_prices: &[i64; NUM_COLLATERAL],
    stats: &mut ClearinghouseStats,
    hasher: &mut Xxh64,
) {
    let mut step = 0;
    while step < MAX_POSITIONS_PER_ACCT * 2 {
        let health = compute_cross_health(acct, markets, collateral_prices);
        if health.maint_margin == 0 || health.health_bps >= 10_000 {
            break;
        }

        // Select cross position with largest maintenance margin contribution
        let mut best_idx: isize = -1;
        let mut best_mm: i128 = -1;
        let mut best_notional: i128 = 0;
        let mut best_tier: usize = 0;

        let mut p = 0;
        while p < MAX_POSITIONS_PER_ACCT {
            let pos = &acct.positions[p];
            if pos.active && pos.size != 0 && pos.mode == MarginMode::Cross {
                let mid = pos.market_id as usize;
                let not = position_notional(pos.size, markets[mid].mark_price);
                let (pmm, tidx) =
                    maintenance_margin_for_notional(mid, not, markets[mid].vol_mult_bps);
                if pmm > best_mm {
                    best_mm = pmm;
                    best_idx = p as isize;
                    best_notional = not;
                    best_tier = tidx;
                }
            }
            p += 1;
        }

        if best_idx < 0 {
            break;
        }
        let pidx = best_idx as usize;
        let mid = acct.positions[pidx].market_id as usize;
        let mark = markets[mid].mark_price;
        let old_size = acct.positions[pidx].size;

        // Determine partial vs full close:
        // Target bringing equity / MM back to 1.25x (12500 bps) or stepping down 1 tier.
        let mut close_frac_bps: i128 = BPS_SCALE;
        if health.equity > 0 && best_mm > 0 {
            let target_mm_total = (health.equity * BPS_SCALE) / 12_500;
            let excess_mm = health.maint_margin - target_mm_total;
            if excess_mm > 0 && excess_mm < best_mm {
                let mut frac = (excess_mm * BPS_SCALE) / best_mm;
                if best_tier > 0 {
                    let prev_bound = MARKETS[mid].tiers[best_tier - 1].max_notional;
                    let tier_frac = ((best_notional - prev_bound) * BPS_SCALE) / best_notional;
                    if tier_frac > frac {
                        frac = tier_frac;
                    }
                }
                if frac < 2500 {
                    frac = 2500;
                }
                if frac < BPS_SCALE {
                    close_frac_bps = frac;
                }
            }
        }

        let close_size = (((old_size as i128) * close_frac_bps) / BPS_SCALE) as i64;
        let close_size = if close_size == 0 || close_frac_bps >= 9500 {
            old_size
        } else {
            close_size
        };

        let close_notional = position_notional(close_size, mark);
        let slip_bps = liquidation_slippage_bps(mid, close_notional);
        let exec_price = if old_size > 0 {
            (mark as i128 * (BPS_SCALE - slip_bps as i128)) / BPS_SCALE
        } else {
            (mark as i128 * (BPS_SCALE + slip_bps as i128)) / BPS_SCALE
        } as i64;

        let realized = ((close_size as i128)
            * ((exec_price as i128) - (acct.positions[pidx].entry_price as i128)))
            / (PRICE_SCALE as i128);
        let fee = (close_notional * (MARKETS[mid].liq_fee_bps as i128)) / BPS_SCALE;
        let ins_share = fee / 2;

        acct.collateral[0] += realized - fee;
        acct.realized_pnl += realized - fee;
        acct.positions[pidx].size -= close_size;
        stats.total_liq_notional += close_notional;
        stats.total_liq_fees += fee;
        stats.insurance_fund += ins_share;

        if acct.positions[pidx].size == 0 {
            acct.positions[pidx].active = false;
            acct.liq_count += 1;
            stats.full_liqs += 1;
        } else {
            acct.partial_liq_count += 1;
            stats.partial_liqs += 1;
        }

        hasher.update(&acct.id.to_le_bytes());
        hasher.update(&[mid as u8, 0]);
        hasher.update(&(close_notional as i64).to_le_bytes());
        step += 1;
    }

    // Check if account ended completely flat with negative equity (socialized bad debt)
    let post = compute_cross_health(acct, markets, collateral_prices);
    if post.maint_margin == 0 && post.equity < 0 {
        let bd = -post.equity;
        stats.total_bad_debt += bd;
        if stats.insurance_fund >= bd {
            stats.insurance_fund -= bd;
        } else {
            acct.adl_hits += 1;
            stats.adl_events += 1;
            stats.insurance_fund = 0;
        }
        // Reset bankrupt account's collateral to zero
        let mut c = 0;
        while c < NUM_COLLATERAL {
            acct.collateral[c] = 0;
            c += 1;
        }
    }
}

pub fn run_liquidation_pass(
    accounts: &mut [Account; MAX_ACCOUNTS],
    markets: &[MarketState; NUM_MARKETS],
    collateral_prices: &[i64; NUM_COLLATERAL],
    stats: &mut ClearinghouseStats,
    hasher: &mut Xxh64,
) {
    let mut a = 0;
    while a < MAX_ACCOUNTS {
        liquidate_isolated_positions(&mut accounts[a], markets, stats, hasher);
        liquidate_cross_account(&mut accounts[a], markets, collateral_prices, stats, hasher);
        // Also touch tier lookup for cross positions to track max tier utilization
        let mut p = 0;
        while p < MAX_POSITIONS_PER_ACCT {
            if accounts[a].positions[p].active {
                let mid = accounts[a].positions[p].market_id as usize;
                let n = position_notional(accounts[a].positions[p].size, markets[mid].mark_price);
                let tidx = lookup_tier_idx(mid, n);
                hasher.update(&[tidx as u8]);
            }
            p += 1;
        }
        a += 1;
    }
}
