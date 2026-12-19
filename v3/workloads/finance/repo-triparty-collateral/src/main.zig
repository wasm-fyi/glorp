const std = @import("std");
const rules = @import("rules.zig");
const matcher = @import("matcher.zig");

// 4 MiB static arena inside memory64 linear memory, reset on every benchmark() invocation.
var arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

fn lcgNext(state: *u64) u64 {
    state.* = state.* *% 6364136223846793005 +% 1442695040888963407;
    return state.*;
}

fn generatePortfolio(
    seed: u64,
    lots: *[rules.NUM_LOTS]rules.CollateralLot,
    lenders: *[rules.NUM_LENDERS]rules.LenderShell,
) void {
    var rng: u64 = seed;

    // Build 12 diverse tri-party repo lender shells
    for (0..rules.NUM_LENDERS) |j| {
        const mode = j % 4;
        const allowed_mask: u8 = switch (mode) {
            0 => 0b0000_0011, // MMF-Gov: UST + Agency only
            1 => 0b0000_1111, // MMF-Prime: UST + Agency + MBS + IG Corp
            2 => 0b0011_1111, // Sovereign/FHLB: + Covered
            else => 0b0111_1111, // Hedge/Prime-Dealer: all incl HY + Equity
        };
        const max_rating: u8 = switch (mode) {
            0 => 1, // AA+
            1 => 4, // A
            2 => 6, // BBB
            else => 7, // BB
        };
        const max_tenor: u8 = switch (mode) {
            0 => 5,
            1 => 10,
            2 => 20,
            else => 30,
        };
        const target_cash: i64 = @intCast(60_000 + ((lcgNext(&rng) >> 16) % 240_000));
        const ccy: rules.Currency = @enumFromInt(@as(u2, @intCast(j % 3)));
        lenders[j] = .{
            .id = @intCast(j),
            .target_cash_k = target_cash,
            .allowed_mask = allowed_mask,
            .max_rating_notch = max_rating,
            .max_tenor_years = max_tenor,
            .primary_currency = ccy,
            .allow_cross_ccy = (mode >= 2),
            .is_bank_dealer = (j % 3 == 2),
            .affiliate_issuer = @intCast((j * 2 + 3) % rules.NUM_ISSUERS),
            .issuer_cap_bps = if (mode == 0) 2500 else 1500, // 25% Gov / 15% Prime
            .rate_bps = 485 + @as(i64, @intCast(mode * 12)),
        };
    }

    // Build 96 dealer collateral lots across 24 issuers
    for (0..rules.NUM_LOTS) |i| {
        const ac: rules.AssetClass = @enumFromInt(@as(u3, @intCast(i % 7)));
        const issuer: u16 = @intCast(i % rules.NUM_ISSUERS);
        const sector: rules.Sector = switch (ac) {
            .ust => .sovereign,
            .agency => .gse,
            .covered => .bank,
            .mbs => .gse,
            else => if (issuer % 3 == 0) .bank else if (issuer % 3 == 1) .industrial else .tech,
        };
        const rating: u8 = switch (ac) {
            .ust => 0,
            .agency => 1,
            .covered => @intCast(1 + (i % 3)),
            .mbs => @intCast(1 + (i % 2)),
            .ig_corp => @intCast(2 + (i % 5)),
            .hy_corp => 7,
            .equity_main => @intCast(3 + (i % 3)),
        };
        const tenor: u8 = switch (ac) {
            .equity_main => 1,
            else => @intCast(1 + ((lcgNext(&rng) >> 20) % 25)),
        };
        const ccy: rules.Currency = @enumFromInt(@as(u2, @intCast((i + 1) % 3)));
        const mv: i64 = @intCast(25_000 + ((lcgNext(&rng) >> 16) % 95_000));
        const opp_bps: i64 = switch (ac) {
            .ust => 8,
            .agency => 14,
            .covered => 20,
            .mbs => 24,
            .ig_corp => 36,
            .hy_corp => 62,
            .equity_main => 48,
        };
        lots[i] = .{
            .id = @intCast(i),
            .asset_class = ac,
            .issuer_id = issuer,
            .sector = sector,
            .rating_notch = rating,
            .tenor_years = tenor,
            .currency = ccy,
            .market_value_k = mv,
            .opp_cost_bps = opp_bps,
        };
    }
}

fn mixBytes(h: *std.crypto.hash.Blake3, val: anytype) void {
    const bytes = std.mem.asBytes(&val);
    h.update(bytes);
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var hasher = std.crypto.hash.Blake3.init(.{});

    // Run 3 daily tri-party repo collateral optimization cycles (base, stress downgrade, liquidity squeeze)
    const seeds = [3]u64{ 0x5245504F_00000001, 0x5245504F_00000002, 0x5245504F_00000003 };
    for (seeds, 0..) |seed, cycle| {
        fba.reset();
        var lots: [rules.NUM_LOTS]rules.CollateralLot = undefined;
        var lenders: [rules.NUM_LENDERS]rules.LenderShell = undefined;
        generatePortfolio(seed, &lots, &lenders);

        if (cycle == 1) {
            // Stress cycle: downgrade non-sovereign lots by 1 notch & tighten bank caps
            for (&lots) |*lot| {
                if (lot.asset_class != .ust and lot.rating_notch < 7) {
                    lot.rating_notch += 1;
                }
            }
        } else if (cycle == 2) {
            // Squeeze cycle: cut dealer collateral MV by 15% and raise cross-ccy demand
            for (&lots) |*lot| {
                lot.market_value_k = @divFloor(lot.market_value_k * 85, 100);
            }
            for (&lenders) |*l| {
                l.allow_cross_ccy = true;
            }
        }

        // Sort lots deterministically by opportunity cost then market value using std.sort
        std.sort.pdq(rules.CollateralLot, &lots, {}, struct {
            fn lessThan(_: void, a: rules.CollateralLot, b: rules.CollateralLot) bool {
                if (a.opp_cost_bps != b.opp_cost_bps) return a.opp_cost_bps < b.opp_cost_bps;
                return a.id < b.id;
            }
        }.lessThan);

        const rep = matcher.runTripartyMatch(alloc, &lots, &lenders) catch unreachable;

        mixBytes(&hasher, rep.total_target_cash_k);
        mixBytes(&hasher, rep.total_matched_cash_k);
        mixBytes(&hasher, rep.total_mv_pledged_k);
        mixBytes(&hasher, rep.total_weighted_cost);
        mixBytes(&hasher, rep.total_weighted_haircut);
        for (rep.rejected_counts) |rc| mixBytes(&hasher, rc);
        for (rep.lender_filled) |lf| mixBytes(&hasher, lf);
        for (rep.lender_shortfall) |ls| mixBytes(&hasher, ls);
        for (rep.issuer_used_by_lender) |iu| mixBytes(&hasher, iu);
    }

    var out: [32]u8 = undefined;
    hasher.final(&out);
    return std.mem.readInt(u64, out[0..8], .little);
}
