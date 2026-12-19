use crate::tiers::{
    maintenance_margin_for_notional, BPS_SCALE, COLLATERALS, MARKETS, NUM_COLLATERAL, NUM_MARKETS,
    PRICE_SCALE,
};
use libm::{exp, fabs, sqrt};

pub const MAX_ACCOUNTS: usize = 64;
pub const MAX_POSITIONS_PER_ACCT: usize = 8;

#[derive(Copy, Clone, PartialEq, Eq)]
pub enum MarginMode {
    Cross,
    Isolated,
}

#[derive(Copy, Clone)]
pub struct Position {
    pub active: bool,
    pub market_id: u8,
    pub mode: MarginMode,
    /// Signed size in contracts * 1e-6 (positive = long, negative = short)
    pub size: i64,
    /// Weighted average entry price in PRICE_SCALE
    pub entry_price: i64,
    /// Dedicated margin if Isolated (in USD * PRICE_SCALE)
    pub isolated_margin: i128,
    /// Cumulative funding paid/received (in USD * PRICE_SCALE)
    pub cum_funding: i128,
}

impl Position {
    pub const fn empty() -> Self {
        Self {
            active: false,
            market_id: 0,
            mode: MarginMode::Cross,
            size: 0,
            entry_price: 0,
            isolated_margin: 0,
            cum_funding: 0,
        }
    }
}

#[derive(Copy, Clone)]
pub struct Account {
    pub id: u32,
    /// Collateral balances in asset units * 1e-6 (USDC, BTC, ETH, SOL)
    pub collateral: [i128; NUM_COLLATERAL],
    pub positions: [Position; MAX_POSITIONS_PER_ACCT],
    pub realized_pnl: i128,
    pub liq_count: u32,
    pub partial_liq_count: u32,
    pub adl_hits: u32,
}

impl Account {
    pub const fn empty() -> Self {
        Self {
            id: 0,
            collateral: [0; NUM_COLLATERAL],
            positions: [Position::empty(); MAX_POSITIONS_PER_ACCT],
            realized_pnl: 0,
            liq_count: 0,
            partial_liq_count: 0,
            adl_hits: 0,
        }
    }
}

#[derive(Copy, Clone)]
pub struct MarketState {
    pub mark_price: i64,
    pub index_price: i64,
    pub ewma_var: f64,
    pub vol_mult_bps: i64,
    pub funding_rate_bps: i64, // 8-hour rate in bps * 100 (1e-6)
}

#[derive(Copy, Clone)]
pub struct CrossHealth {
    pub collateral_usd: i128,
    pub cross_upnl: i128,
    pub equity: i128,
    pub maint_margin: i128,
    /// Health ratio scaled by 10_000 (10_000 = 1.00 = liquidation threshold)
    pub health_bps: i64,
}

#[inline]
pub fn position_notional(size: i64, price: i64) -> i128 {
    let abs_sz = if size < 0 { -(size as i128) } else { size as i128 };
    (abs_sz * (price as i128)) / (PRICE_SCALE as i128)
}

#[inline]
pub fn position_upnl(pos: &Position, mark_price: i64) -> i128 {
    if !pos.active || pos.size == 0 {
        return 0;
    }
    let diff = (mark_price as i128) - (pos.entry_price as i128);
    ((pos.size as i128) * diff) / (PRICE_SCALE as i128)
}

pub fn update_market_volatility(
    ms: &mut MarketState,
    market_id: usize,
    new_mark: i64,
    new_index: i64,
) {
    let prev = ms.mark_price as f64;
    let curr = new_mark as f64;
    if prev > 0.0 {
        let ret = (curr - prev) / prev;
        // RiskMetrics EWMA lambda = 0.94
        ms.ewma_var = 0.94 * ms.ewma_var + 0.06 * ret * ret;
        let ann_vol = sqrt(ms.ewma_var * 365.0 * 24.0);
        let base_vol = MARKETS[market_id].base_vol_annual;
        let ratio = if ann_vol > base_vol {
            ann_vol / base_vol
        } else {
            1.0
        };
        // Cap dynamic volatility multiplier at 1.75x using smooth exponential saturation
        let mult = 1.0 + 0.75 * (1.0 - exp(-(ratio - 1.0) * 1.4));
        let mult_bps = (mult * 10_000.0) as i64;
        ms.vol_mult_bps = if mult_bps < 10_000 {
            10_000
        } else if mult_bps > 17_500 {
            17_500
        } else {
            mult_bps
        };
    }
    ms.mark_price = new_mark;
    ms.index_price = new_index;

    // Funding rate clamped premium index (mark - index) / index
    if new_index > 0 {
        let prem = ((new_mark - new_index) as f64) / (new_index as f64);
        let clamped = if fabs(prem) < 0.0005 {
            0.0001 // base interest rate 1 bps
        } else {
            let damp = if prem > 0.0 { prem - 0.0004 } else { prem + 0.0004 };
            0.0001 + damp
        };
        let mut fr = (clamped * 1_000_000.0) as i64;
        if fr > 7500 {
            fr = 7500;
        } else if fr < -7500 {
            fr = -7500;
        }
        ms.funding_rate_bps = fr;
    }
}

pub fn collateral_value_usd(acct: &Account, collateral_prices: &[i64; NUM_COLLATERAL]) -> i128 {
    let mut total: i128 = 0;
    let mut c = 0;
    while c < NUM_COLLATERAL {
        let bal = acct.collateral[c];
        if bal != 0 {
            let spec = &COLLATERALS[c];
            let raw_usd = (bal * (collateral_prices[c] as i128)) / (PRICE_SCALE as i128);
            // Haircut only positive collateral; negative USDC/debt counts 100%
            if raw_usd > 0 {
                total += (raw_usd * (spec.haircut_bps as i128)) / BPS_SCALE;
            } else {
                total += raw_usd;
            }
        }
        c += 1;
    }
    total
}

pub fn compute_cross_health(
    acct: &Account,
    markets: &[MarketState; NUM_MARKETS],
    collateral_prices: &[i64; NUM_COLLATERAL],
) -> CrossHealth {
    let col_usd = collateral_value_usd(acct, collateral_prices);
    let mut upnl: i128 = 0;
    let mut mm: i128 = 0;

    let mut i = 0;
    while i < MAX_POSITIONS_PER_ACCT {
        let pos = &acct.positions[i];
        if pos.active && pos.size != 0 && pos.mode == MarginMode::Cross {
            let mid = pos.market_id as usize;
            let mark = markets[mid].mark_price;
            upnl += position_upnl(pos, mark);
            let notional = position_notional(pos.size, mark);
            let (pos_mm, _) =
                maintenance_margin_for_notional(mid, notional, markets[mid].vol_mult_bps);
            mm += pos_mm;
        }
        i += 1;
    }

    let equity = col_usd + upnl;
    let health_bps = if mm <= 0 {
        100_000 // healthy (no cross exposure)
    } else if equity <= 0 {
        0
    } else {
        let ratio = (equity * BPS_SCALE) / mm;
        if ratio > 100_000 {
            100_000
        } else {
            ratio as i64
        }
    };

    CrossHealth {
        collateral_usd: col_usd,
        cross_upnl: upnl,
        equity,
        maint_margin: mm,
        health_bps,
    }
}

pub fn apply_funding_settlement(
    accounts: &mut [Account; MAX_ACCOUNTS],
    markets: &[MarketState; NUM_MARKETS],
) -> i128 {
    let mut total_abs_funding: i128 = 0;
    let mut a = 0;
    while a < MAX_ACCOUNTS {
        let acct = &mut accounts[a];
        let mut p = 0;
        while p < MAX_POSITIONS_PER_ACCT {
            if acct.positions[p].active && acct.positions[p].size != 0 {
                let mid = acct.positions[p].market_id as usize;
                let mark = markets[mid].mark_price;
                let signed_notional =
                    ((acct.positions[p].size as i128) * (mark as i128)) / (PRICE_SCALE as i128);
                // Positive funding rate: longs pay shorts
                let payment = (signed_notional * (markets[mid].funding_rate_bps as i128)) / 1_000_000;
                acct.positions[p].cum_funding -= payment;
                if acct.positions[p].mode == MarginMode::Isolated {
                    acct.positions[p].isolated_margin -= payment;
                    if acct.positions[p].isolated_margin < 0 {
                        // Overflow from USDC collateral if available
                        acct.collateral[0] += acct.positions[p].isolated_margin;
                        acct.positions[p].isolated_margin = 0;
                    }
                } else {
                    acct.collateral[0] -= payment;
                }
                total_abs_funding += if payment < 0 { -payment } else { payment };
            }
            p += 1;
        }
        a += 1;
    }
    total_abs_funding
}
