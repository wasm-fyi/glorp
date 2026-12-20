pub const NUM_MARKETS: usize = 8;
pub const NUM_TIERS: usize = 5;
pub const NUM_COLLATERAL: usize = 4;

/// Basis-point scale: 10_000 = 100%, 1 = 0.01% = 1e-4
pub const BPS_SCALE: i128 = 10_000;
/// Fixed-point USD & price scale: 1_000_000 = $1.00 (1e-6)
pub const PRICE_SCALE: i64 = 1_000_000;

#[derive(Copy, Clone)]
pub struct MarginTier {
    /// Upper notional bound in USD * PRICE_SCALE (i128 for large notionals)
    pub max_notional: i128,
    /// Maintenance margin ratio in bps (e.g., 50 = 0.50%)
    pub mmr_bps: i64,
    /// Initial margin ratio in bps (e.g., 100 = 1.00%)
    #[allow(dead_code)]
    pub imr_bps: i64,
    /// Continuous maintenance deduction in USD * PRICE_SCALE
    pub maint_deduction: i128,
}

#[derive(Copy, Clone)]
pub struct MarketSpec {
    #[allow(dead_code)]
    pub id: u8,
    pub base_mark_price: i64,   // in PRICE_SCALE
    pub liq_fee_bps: i64,       // e.g., 50 bps = 0.50%
    pub book_depth_usd: i128,   // notional depth for slippage model
    pub base_vol_annual: f64,   // annualized volatility for dynamic add-on
    pub tiers: [MarginTier; NUM_TIERS],
}

#[derive(Copy, Clone)]
pub struct CollateralSpec {
    #[allow(dead_code)]
    pub id: u8,
    pub haircut_bps: i64,       // e.g., 10000 = 100% (USD), 9500 = 95% (BTC)
    pub base_price: i64,        // in PRICE_SCALE
}

pub const COLLATERALS: [CollateralSpec; NUM_COLLATERAL] = [
    CollateralSpec { id: 0, haircut_bps: 10_000, base_price: 1_000_000 },       // USDC
    CollateralSpec { id: 1, haircut_bps: 9_600,  base_price: 92_000_000_000 },  // BTC ($92,000)
    CollateralSpec { id: 2, haircut_bps: 9_400,  base_price: 3_200_000_000 },   // ETH ($3,200)
    CollateralSpec { id: 3, haircut_bps: 8_800,  base_price: 185_000_000 },     // SOL ($185)
];

const fn make_tiers(
    bounds: [i128; NUM_TIERS],
    mmr: [i64; NUM_TIERS],
    imr: [i64; NUM_TIERS],
) -> [MarginTier; NUM_TIERS] {
    let mut out = [MarginTier {
        max_notional: 0,
        mmr_bps: 0,
        imr_bps: 0,
        maint_deduction: 0,
    }; NUM_TIERS];
    let mut prev_bound: i128 = 0;
    let mut prev_ded: i128 = 0;
    let mut i = 0;
    while i < NUM_TIERS {
        let ded = if i == 0 {
            0
        } else {
            prev_ded + (prev_bound * ((mmr[i] - mmr[i - 1]) as i128)) / BPS_SCALE
        };
        out[i] = MarginTier {
            max_notional: bounds[i],
            mmr_bps: mmr[i],
            imr_bps: imr[i],
            maint_deduction: ded,
        };
        prev_bound = bounds[i];
        prev_ded = ded;
        i += 1;
    }
    out
}

const S: i128 = 1_000_000;

pub const MARKETS: [MarketSpec; NUM_MARKETS] = [
    MarketSpec {
        id: 0, // BTC-PERP
        base_mark_price: 92_000_000_000,
        liq_fee_bps: 40,
        book_depth_usd: 12_000_000 * S,
        base_vol_annual: 0.58,
        tiers: make_tiers(
            [100_000 * S, 500_000 * S, 2_000_000 * S, 10_000_000 * S, 100_000_000 * S],
            [50, 100, 200, 500, 1000],
            [100, 200, 400, 1000, 2000],
        ),
    },
    MarketSpec {
        id: 1, // ETH-PERP
        base_mark_price: 3_200_000_000,
        liq_fee_bps: 45,
        book_depth_usd: 8_000_000 * S,
        base_vol_annual: 0.68,
        tiers: make_tiers(
            [80_000 * S, 400_000 * S, 1_500_000 * S, 6_000_000 * S, 60_000_000 * S],
            [55, 110, 220, 550, 1100],
            [110, 220, 440, 1100, 2200],
        ),
    },
    MarketSpec {
        id: 2, // SOL-PERP
        base_mark_price: 185_000_000,
        liq_fee_bps: 60,
        book_depth_usd: 3_500_000 * S,
        base_vol_annual: 0.92,
        tiers: make_tiers(
            [50_000 * S, 250_000 * S, 1_000_000 * S, 4_000_000 * S, 40_000_000 * S],
            [80, 150, 300, 700, 1400],
            [160, 300, 600, 1400, 2800],
        ),
    },
    MarketSpec {
        id: 3, // AVAX-PERP
        base_mark_price: 38_500_000,
        liq_fee_bps: 75,
        book_depth_usd: 1_800_000 * S,
        base_vol_annual: 1.05,
        tiers: make_tiers(
            [30_000 * S, 150_000 * S, 600_000 * S, 2_500_000 * S, 25_000_000 * S],
            [100, 200, 400, 850, 1600],
            [200, 400, 800, 1700, 3200],
        ),
    },
    MarketSpec {
        id: 4, // ARB-PERP
        base_mark_price: 1_120_000,
        liq_fee_bps: 80,
        book_depth_usd: 1_200_000 * S,
        base_vol_annual: 1.15,
        tiers: make_tiers(
            [25_000 * S, 100_000 * S, 400_000 * S, 1_500_000 * S, 15_000_000 * S],
            [110, 220, 450, 900, 1800],
            [220, 440, 900, 1800, 3600],
        ),
    },
    MarketSpec {
        id: 5, // LINK-PERP
        base_mark_price: 21_400_000,
        liq_fee_bps: 65,
        book_depth_usd: 2_200_000 * S,
        base_vol_annual: 0.88,
        tiers: make_tiers(
            [40_000 * S, 200_000 * S, 800_000 * S, 3_000_000 * S, 30_000_000 * S],
            [90, 180, 360, 750, 1500],
            [180, 360, 720, 1500, 3000],
        ),
    },
    MarketSpec {
        id: 6, // SUI-PERP
        base_mark_price: 3_450_000,
        liq_fee_bps: 85,
        book_depth_usd: 1_400_000 * S,
        base_vol_annual: 1.25,
        tiers: make_tiers(
            [25_000 * S, 120_000 * S, 500_000 * S, 2_000_000 * S, 20_000_000 * S],
            [120, 250, 500, 1000, 2000],
            [240, 500, 1000, 2000, 4000],
        ),
    },
    MarketSpec {
        id: 7, // OP-PERP
        base_mark_price: 2_380_000,
        liq_fee_bps: 80,
        book_depth_usd: 1_300_000 * S,
        base_vol_annual: 1.10,
        tiers: make_tiers(
            [25_000 * S, 120_000 * S, 500_000 * S, 2_000_000 * S, 20_000_000 * S],
            [115, 230, 460, 950, 1900],
            [230, 460, 920, 1900, 3800],
        ),
    },
];

#[inline]
pub fn lookup_tier_idx(market_id: usize, notional: i128) -> usize {
    let tiers = &MARKETS[market_id].tiers;
    let mut i = 0;
    while i < NUM_TIERS - 1 {
        if notional <= tiers[i].max_notional {
            return i;
        }
        i += 1;
    }
    NUM_TIERS - 1
}

/// Computes piecewise-linear continuous maintenance margin for a given notional.
/// Also applies a mild realized-volatility regime multiplier (in bps, 10_000 = 1.0x).
#[inline]
pub fn maintenance_margin_for_notional(
    market_id: usize,
    notional: i128,
    vol_mult_bps: i64,
) -> (i128, usize) {
    if notional <= 0 {
        return (0, 0);
    }
    let idx = lookup_tier_idx(market_id, notional);
    let tier = &MARKETS[market_id].tiers[idx];
    let base_mm = (notional * (tier.mmr_bps as i128)) / BPS_SCALE - tier.maint_deduction;
    let adj_mm = (base_mm * (vol_mult_bps as i128)) / BPS_SCALE;
    (if adj_mm > 0 { adj_mm } else { 0 }, idx)
}
