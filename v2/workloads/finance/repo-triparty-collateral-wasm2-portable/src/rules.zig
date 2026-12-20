const std = @import("std");

pub const NUM_LENDERS: usize = 12;
pub const NUM_ISSUERS: usize = 24;
pub const NUM_LOTS: usize = 96;

pub const AssetClass = enum(u8) {
    ust = 0,
    agency = 1,
    mbs = 2,
    ig_corp = 3,
    hy_corp = 4,
    covered = 5,
    equity_main = 6,
};

pub const Sector = enum(u8) {
    sovereign = 0,
    gse = 1,
    bank = 2,
    insurer = 3,
    industrial = 4,
    tech = 5,
};

pub const Currency = enum(u8) {
    usd = 0,
    eur = 1,
    gbp = 2,
};

pub const CollateralLot = struct {
    id: u16,
    asset_class: AssetClass,
    issuer_id: u16,
    sector: Sector,
    rating_notch: u8, // 0=AAA, 1=AA+, 2=AA, 3=A+, 4=A, 5=BBB+, 6=BBB, 7=BB
    tenor_years: u8,
    currency: Currency,
    market_value_k: i64, // $ thousands
    opp_cost_bps: i64,   // internal dealer funding drag bps
};

pub const LenderShell = struct {
    id: u16,
    target_cash_k: i64,
    allowed_mask: u8, // bitmask of AssetClass
    max_rating_notch: u8,
    max_tenor_years: u8,
    primary_currency: Currency,
    allow_cross_ccy: bool,
    is_bank_dealer: bool,
    affiliate_issuer: u16,
    issuer_cap_bps: i64, // e.g. 1200 = 12% of lender target
    rate_bps: i64,
};

pub const Eligibility = struct {
    eligible: bool,
    haircut_bps: i64,
    effective_cash_k: i64,
    unit_cost: i64,
    reject_reason: u8, // 0=ok, 1=class, 2=rating, 3=tenor, 4=ccy, 5=wwr_affil, 6=wwr_sector
};

/// Basel III / NY Fed Tri-Party Repo supervisory haircut schedule (bps).
pub fn computeHaircutBps(lot: CollateralLot, lender: LenderShell) i64 {
    const tenor_idx: usize = if (lot.tenor_years <= 1) 0 else if (lot.tenor_years <= 5) 1 else if (lot.tenor_years <= 10) 2 else 3;

    const base_bps: i64 = switch (lot.asset_class) {
        .ust => ([4]i64{ 50, 150, 250, 400 })[tenor_idx],
        .agency => ([4]i64{ 100, 200, 350, 500 })[tenor_idx],
        .covered => ([4]i64{ 150, 300, 450, 650 })[tenor_idx],
        .mbs => ([4]i64{ 200, 400, 600, 800 })[tenor_idx],
        .ig_corp => blk: {
            const tier_add: i64 = if (lot.rating_notch <= 2) 0 else if (lot.rating_notch <= 4) 150 else 350;
            break :blk ([4]i64{ 200, 400, 650, 900 })[tenor_idx] + tier_add;
        },
        .hy_corp => 1500 + @as(i64, @intCast(tenor_idx)) * 250,
        .equity_main => 1500,
    };

    const fx_addon: i64 = if (lot.currency != lender.primary_currency) 800 else 0;
    return base_bps + fx_addon;
}

pub fn evaluateEligibility(lot: CollateralLot, lender: LenderShell) Eligibility {
    const class_bit: u8 = @as(u8, 1) << @as(u3, @intCast(@intFromEnum(lot.asset_class)));
    if ((lender.allowed_mask & class_bit) == 0) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 1 };
    }
    if (lot.rating_notch > lender.max_rating_notch) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 2 };
    }
    if (lot.tenor_years > lender.max_tenor_years) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 3 };
    }
    if (!lender.allow_cross_ccy and lot.currency != lender.primary_currency) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 4 };
    }
    // Specific Wrong-Way Risk: issuer is affiliate of lender
    if (lot.issuer_id == lender.affiliate_issuer) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 5 };
    }
    // General Wrong-Way Risk: bank/dealer lender cannot take bank-sector collateral
    if (lender.is_bank_dealer and lot.sector == .bank) {
        return .{ .eligible = false, .haircut_bps = 0, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 6 };
    }

    const hc = computeHaircutBps(lot, lender);
    // Cash value = MV * (10000 - hc) / 10000
    const eff_cash = @divFloor(lot.market_value_k * (10000 - hc), 10000);
    if (eff_cash <= 0) {
        return .{ .eligible = false, .haircut_bps = hc, .effective_cash_k = 0, .unit_cost = 0, .reject_reason = 1 };
    }

    // Economic allocation cost per unit cash: dealer opportunity cost + haircut drag
    const unit_cost = @divFloor((lot.opp_cost_bps * 10 + hc * 4) * 10000, 10000 - hc);
    return .{
        .eligible = true,
        .haircut_bps = hc,
        .effective_cash_k = eff_cash,
        .unit_cost = unit_cost,
        .reject_reason = 0,
    };
}
