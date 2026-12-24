const ASSETS: usize = 32;
const PORTFOLIOS: usize = 64;

var prices: [ASSETS]i32 = undefined;
var shocked_prices: [ASSETS]i32 = undefined;
var haircuts_bps: [ASSETS]i32 = undefined;
var positions: [PORTFOLIOS * ASSETS]i32 = undefined;
var cash_collat: [PORTFOLIOS]i64 = undefined;

fn lcg(s: *u32) u32 {
    s.* = s.* *% 1664525 +% 1013904223;
    return s.*;
}

export fn benchmark() u32 {
    var rng: u32 = 0x19283746;

    for (0..ASSETS) |a| {
        prices[a] = @intCast(500 + (lcg(&rng) >> 16) % 4500);
        haircuts_bps[a] = @intCast(500 + (a % 6) * 400); // 5% to 25% haircut
    }

    for (0..PORTFOLIOS) |p| {
        cash_collat[p] = @intCast(50000 + (lcg(&rng) >> 14) % 200000);
        for (0..ASSETS) |a| {
            const r = @as(i32, @intCast((lcg(&rng) >> 16) % 201)) - 100;
            positions[p * ASSETS + a] = r * 5;
        }
    }

    var margin_calls: u32 = 0;
    var total_shortfall: i64 = 0;
    var h: u32 = 0x811c9dc5;

    // Evaluate 12 stress shock scenarios across all portfolios.
    for (0..12) |scen| {
        @memcpy(shocked_prices[0..ASSETS], prices[0..ASSETS]);
        for (0..ASSETS) |a| {
            const shock_bps: i32 = @as(i32, @intCast(((a * 17 + scen * 29) % 31))) * 100 - 1500;
            shocked_prices[a] = @divTrunc(shocked_prices[a] * (10000 + shock_bps), 10000);
            if (shocked_prices[a] < 10) shocked_prices[a] = 10;
        }

        for (0..PORTFOLIOS) |p| {
            var net_equity: i64 = cash_collat[p];
            var gross_req: i64 = 0;
            var collat_val: i64 = cash_collat[p];

            for (0..ASSETS) |a| {
                const pos: i64 = positions[p * ASSETS + a];
                const px: i64 = shocked_prices[a];
                const mv = pos * px;
                net_equity += mv;
                const abs_mv = if (mv < 0) -mv else mv;
                gross_req += @divTrunc(abs_mv * 1500, 10000); // 15% initial margin
                if (mv > 0) {
                    collat_val += @divTrunc(mv * (10000 - haircuts_bps[a]), 10000);
                }
            }

            const avail = if (net_equity < collat_val) net_equity else collat_val;
            if (avail < gross_req) {
                const shortfall = gross_req - avail;
                total_shortfall +%= shortfall;
                margin_calls +%= 1;
                h = (h *% 16777619) ^ @as(u32, @truncate(@as(u64, @bitCast(shortfall))));
            }
        }
    }

    return h ^ (margin_calls *% 2654435761) ^ @as(u32, @truncate(@as(u64, @bitCast(total_shortfall))));
}
