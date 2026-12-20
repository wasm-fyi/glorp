#![no_std]

mod clearing;
mod liquidation;
mod tiers;

use clearing::{
    apply_funding_settlement, compute_cross_health, update_market_volatility, Account, MarginMode,
    MarketState, Position, MAX_ACCOUNTS, MAX_POSITIONS_PER_ACCT,
};
use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use liquidation::{run_liquidation_pass, ClearinghouseStats};
use tiers::{COLLATERALS, MARKETS, NUM_COLLATERAL, NUM_MARKETS, PRICE_SCALE};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

struct StateCell<T>(UnsafeCell<T>);
unsafe impl<T> Sync for StateCell<T> {}

struct ClearingWorkspace {
    accounts: [Account; MAX_ACCOUNTS],
    markets: [MarketState; NUM_MARKETS],
    collateral_prices: [i64; NUM_COLLATERAL],
}

static WORKSPACE: StateCell<ClearingWorkspace> = StateCell(UnsafeCell::new(ClearingWorkspace {
    accounts: [Account::empty(); MAX_ACCOUNTS],
    markets: [MarketState {
        mark_price: 0,
        index_price: 0,
        ewma_var: 0.0,
        vol_mult_bps: 10_000,
        funding_rate_bps: 0,
    }; NUM_MARKETS],
    collateral_prices: [0; NUM_COLLATERAL],
}));

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn init_clearinghouse(ws: &mut ClearingWorkspace) {
    let mut rng: u64 = 0x51A9_C1EA_7146_0001;

    let mut m = 0;
    while m < NUM_MARKETS {
        let base = MARKETS[m].base_mark_price;
        ws.markets[m] = MarketState {
            mark_price: base,
            index_price: base,
            ewma_var: (MARKETS[m].base_vol_annual * MARKETS[m].base_vol_annual) / (365.0 * 24.0),
            vol_mult_bps: 10_000,
            funding_rate_bps: 100,
        };
        m += 1;
    }

    let mut c = 0;
    while c < NUM_COLLATERAL {
        ws.collateral_prices[c] = COLLATERALS[c].base_price;
        c += 1;
    }

    let mut a = 0;
    while a < MAX_ACCOUNTS {
        let mut acct = Account::empty();
        acct.id = (a as u32) + 1000;

        // Assign diverse collateral mixes (some pure USDC, some multi-collateral BTC/ETH/SOL)
        let r_col = splitmix64(&mut rng);
        let tier_bucket = a % 4;
        let base_usdc: i128 = match tier_bucket {
            0 => 18_000 * (PRICE_SCALE as i128),
            1 => 75_000 * (PRICE_SCALE as i128),
            2 => 260_000 * (PRICE_SCALE as i128),
            _ => 950_000 * (PRICE_SCALE as i128),
        };
        acct.collateral[0] = base_usdc + (((r_col % 15_000) as i128) * (PRICE_SCALE as i128));
        if a % 3 == 0 {
            acct.collateral[1] = (((r_col >> 16) % 3) as i128 + 1) * (PRICE_SCALE as i128) / 2;
        }
        if a % 2 == 0 {
            acct.collateral[2] = (((r_col >> 24) % 12) as i128 + 2) * (PRICE_SCALE as i128);
        }
        if a % 5 == 0 {
            acct.collateral[3] = (((r_col >> 32) % 80) as i128 + 10) * (PRICE_SCALE as i128);
        }

        // Populate 3..6 perpetual positions with varied leverage (5x..35x) & Cross/Isolated modes
        let num_pos = 3 + (a % 4);
        let mut p = 0;
        while p < num_pos && p < MAX_POSITIONS_PER_ACCT {
            let mid = (a * 3 + p * 5) % NUM_MARKETS;
            let r_pos = splitmix64(&mut rng);
            let mark = MARKETS[mid].base_mark_price;
            // Target notional 0.8x to 14x of account equity per leg
            let lev_mult = 2 + ((r_pos % 12) as i128);
            let leg_notional = (base_usdc * lev_mult) / (num_pos as i128);
            let abs_qty = ((leg_notional * (PRICE_SCALE as i128)) / (mark as i128)) as i64;
            let is_short = ((r_pos >> 40) & 1) == 1;
            let signed_qty = if is_short { -abs_qty } else { abs_qty };
            let mode = if (a + p) % 4 == 0 {
                MarginMode::Isolated
            } else {
                MarginMode::Cross
            };
            let iso_margin = if mode == MarginMode::Isolated {
                leg_notional / (6 + ((r_pos >> 48) % 14) as i128)
            } else {
                0
            };
            // Slight entry offset around initial mark
            let entry_offset_bps = ((r_pos >> 8) % 160) as i64 - 80;
            let entry_price =
                ((mark as i128) * (10_000 + entry_offset_bps as i128) / 10_000) as i64;

            acct.positions[p] = Position {
                active: abs_qty > 0,
                market_id: mid as u8,
                mode,
                size: signed_qty,
                entry_price,
                isolated_margin: iso_margin,
                cum_funding: 0,
            };
            p += 1;
        }
        ws.accounts[a] = acct;
        a += 1;
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let ws = unsafe { &mut *WORKSPACE.0.get() };
    init_clearinghouse(ws);

    let mut stats = ClearinghouseStats {
        insurance_fund: 2_500_000 * (PRICE_SCALE as i128),
        total_liq_notional: 0,
        total_liq_fees: 0,
        total_bad_debt: 0,
        partial_liqs: 0,
        full_liqs: 0,
        adl_events: 0,
    };

    let mut hasher = Xxh64::new(0x1337_CAFE_BEEF_9901);
    let mut rng: u64 = 0xDE1E_7E00_8888_4242;

    // Simulate 120 market ticks:
    //  - ticks 0..39: steady drift + volatility buildup
    //  - ticks 40..79: sharp correlated market crash (-28% on alts, -18% on BTC/ETH)
    //  - ticks 80..119: volatile relief bounce + short squeeze
    let mut tick: usize = 0;
    while tick < 120 {
        let mut m = 0;
        while m < NUM_MARKETS {
            let r = splitmix64(&mut rng);
            let jitter_bps = ((r % 110) as i64) - 55; // +/-0.55% idiosyncratic noise
            let regime_bps: i64 = if tick < 40 {
                if m % 2 == 0 { 18 } else { -12 }
            } else if tick < 80 {
                // Flash crash: higher beta alts drop sharper
                -52 - (m as i64) * 7
            } else {
                // Rebound / squeeze
                44 + (m as i64) * 5
            };

            let old_mark = ws.markets[m].mark_price as i128;
            let total_bps = 10_000 + regime_bps + jitter_bps;
            let mut new_mark = ((old_mark * (total_bps as i128)) / 10_000) as i64;
            let min_p = MARKETS[m].base_mark_price / 4;
            if new_mark < min_p {
                new_mark = min_p;
            }
            // Index lags mark slightly during rapid moves
            let idx_basis = ((r >> 16) % 40) as i64 - 20;
            let new_index = ((new_mark as i128) * (10_000 + idx_basis as i128) / 10_000) as i64;

            update_market_volatility(&mut ws.markets[m], m, new_mark, new_index);
            m += 1;
        }

        // Sync collateral prices (BTC, ETH, SOL) with perp marks
        ws.collateral_prices[1] = ws.markets[0].index_price;
        ws.collateral_prices[2] = ws.markets[1].index_price;
        ws.collateral_prices[3] = ws.markets[2].index_price;

        if tick % 8 == 7 {
            let f = apply_funding_settlement(&mut ws.accounts, &ws.markets);
            hasher.update(&(f as i64).to_le_bytes());
        }

        run_liquidation_pass(
            &mut ws.accounts,
            &ws.markets,
            &ws.collateral_prices,
            &mut stats,
            &mut hasher,
        );
        tick += 1;
    }

    // Digest final portfolio health & clearinghouse invariants
    let mut a = 0;
    while a < MAX_ACCOUNTS {
        let h = compute_cross_health(&ws.accounts[a], &ws.markets, &ws.collateral_prices);
        hasher.update(&(h.collateral_usd as i64).to_le_bytes());
        hasher.update(&(h.cross_upnl as i64).to_le_bytes());
        hasher.update(&(h.equity as i64).to_le_bytes());
        hasher.update(&(h.maint_margin as i64).to_le_bytes());
        hasher.update(&h.health_bps.to_le_bytes());
        hasher.update(&ws.accounts[a].liq_count.to_le_bytes());
        hasher.update(&ws.accounts[a].partial_liq_count.to_le_bytes());
        a += 1;
    }

    hasher.update(&(stats.insurance_fund as i64).to_le_bytes());
    hasher.update(&(stats.total_liq_notional as i64).to_le_bytes());
    hasher.update(&(stats.total_liq_fees as i64).to_le_bytes());
    hasher.update(&(stats.total_bad_debt as i64).to_le_bytes());
    hasher.update(&stats.partial_liqs.to_le_bytes());
    hasher.update(&stats.full_liqs.to_le_bytes());
    hasher.update(&stats.adl_events.to_le_bytes());

    hasher.digest()
}
