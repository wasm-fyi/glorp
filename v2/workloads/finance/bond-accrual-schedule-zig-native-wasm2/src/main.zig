const PERIODS: usize = 40;
const BONDS: usize = 48;

var cashflows: [PERIODS]i64 = undefined;
var pv_flows: [PERIODS]i64 = undefined;
var pv_copy: [PERIODS]i64 = undefined;

export fn benchmark() u32 {
    const scale: i64 = 10000; // 4 decimal places fixed-point
    var total_pv: i64 = 0;
    var total_amort: i64 = 0;
    var acc: u32 = 0x42424242;

    for (0..BONDS) |b| {
        const face: i64 = (1000 + @as(i64, @intCast((b % 10) * 250))) * scale;
        const coupon_bps: i64 = 250 + @as(i64, @intCast((b * 37) % 450)); // semi-annual bps
        const yield_bps: i64 = 200 + @as(i64, @intCast((b * 53) % 500));
        const n_per: usize = 10 + (b % (PERIODS - 10));

        const coupon_amt: i64 = @divTrunc(face * coupon_bps, 10000);
        for (0..PERIODS) |p| {
            cashflows[p] = 0;
            pv_flows[p] = 0;
        }
        for (0..n_per) |p| {
            cashflows[p] = coupon_amt + (if (p == n_per - 1) face else 0);
        }

        // Discount cashflows using iterative fixed-point discount factor (1 + y)^-t.
        var disc: i64 = scale * 100; // 1_000_000 = 1.0
        var book_val: i64 = 0;
        for (0..n_per) |p| {
            disc = @divTrunc(disc * 10000, 10000 + yield_bps);
            const pv = @divTrunc(cashflows[p] * disc, scale * 100);
            pv_flows[p] = pv;
            book_val += pv;
        }

        @memcpy(pv_copy[0..PERIODS], pv_flows[0..PERIODS]);

        // Effective-interest amortization schedule over the bond's life.
        var carrying = book_val;
        for (0..n_per) |p| {
            const eff_interest = @divTrunc(carrying * yield_bps, 10000);
            const amort = eff_interest - coupon_amt;
            carrying += amort;
            total_amort +%= amort;
            acc = (acc *% 33) ^ @as(u32, @truncate(@as(u64, @bitCast(pv_copy[p] +% carrying))));
        }
        total_pv +%= book_val;
    }

    return acc ^ @as(u32, @truncate(@as(u64, @bitCast(total_pv)))) ^ @as(u32, @truncate(@as(u64, @bitCast(total_amort))));
}
