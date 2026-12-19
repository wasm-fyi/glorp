const std = @import("std");
const curves = @import("curves.zig");
const pricer = @import("pricer.zig");

var arena_buf: [256 * 1024]u8 align(16) = undefined;

fn quantI64(x: f64) i64 {
    return @intFromFloat(@round(x));
}

fn quantI32(x: f64) i32 {
    return @intFromFloat(@round(x));
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const mcurves = alloc.create(curves.MarketCurves) catch return 0xBAD00001;
    const heat_rates = [4]f64{ 7.0, 7.6, 8.4, 9.2 };
    const vom_costs = [4]f64{ 2.50, 3.10, 3.80, 4.50 };
    const mw_capacities = [4]f64{ 450.0, 320.0, 260.0, 180.0 };

    var hasher = std.hash.XxHash64.init(0x9E3779B97F4A7C15);

    for (0..3) |scen| {
        curves.buildSeasonalCurves(scen, mcurves);

        var total_strip_value: f64 = 0.0;
        var total_delta_p: f64 = 0.0;
        var total_delta_g: f64 = 0.0;

        // Portfolio valuation across 4 CCGT power generation tranches x 24 monthly tenors
        for (0..4) |tranche| {
            const hr = heat_rates[tranche];
            const vom = vom_costs[tranche];
            const mw = mw_capacities[tranche];
            // 720 hours/month standard 7x24 baseload-equivalent strip
            const hours_per_month: f64 = 720.0;

            var tenor_pvs: [curves.N_TENORS]f64 = undefined;

            for (0..curves.N_TENORS) |m| {
                // Clean spark spread includes carbon emissions penalty
                const strike_k = vom + mcurves.carbon_cost[m];
                const q = pricer.priceSparkSpreadWithGreeks(
                    mcurves.f_power[m],
                    mcurves.f_gas[m],
                    hr,
                    strike_k,
                    mcurves.vol_power[m],
                    mcurves.vol_gas[m],
                    mcurves.rho_pg[m],
                    mcurves.ttm[m],
                    mcurves.disc_r[m],
                );

                const mwh = mw * hours_per_month;
                tenor_pvs[m] = q.kirk_call * mwh;
                total_strip_value += q.quad_call * mwh;
                total_delta_p += q.delta_power * mwh;
                total_delta_g += q.delta_gas * mwh;

                const rec = [_]i64{
                    quantI64(q.kirk_call * 1e6),
                    quantI64(q.quad_call * 1e6),
                    quantI64(q.margrabe_call * 1e6),
                    @as(i64, quantI32(q.delta_power * 1e5)),
                    @as(i64, quantI32(q.delta_gas * 1e5)),
                    @as(i64, quantI32(q.vega_power * 1e4)),
                    @as(i64, quantI32(q.cross_gamma * 1e6)),
                };
                hasher.update(std.mem.asBytes(&rec));
            }

            // Portfolio variance across 24x24 seasonal correlation matrix
            var port_var: f64 = 0.0;
            for (0..curves.N_TENORS) |i| {
                var row_acc: pricer.Vec2d = .{ 0.0, 0.0 };
                var j: usize = 0;
                while (j < curves.N_TENORS) : (j += 2) {
                    const c_vec: pricer.Vec2d = .{ mcurves.corr_mat[i][j], mcurves.corr_mat[i][j + 1] };
                    const pv_vec: pricer.Vec2d = .{ tenor_pvs[j] * 1e-4, tenor_pvs[j + 1] * 1e-4 };
                    row_acc = @mulAdd(pricer.Vec2d, c_vec, pv_vec, row_acc);
                }
                port_var += (tenor_pvs[i] * 1e-4) * (row_acc[0] + row_acc[1]);
            }
            const q_var = quantI64(port_var);
            hasher.update(std.mem.asBytes(&q_var));
        }

        const summary = [_]i64{
            quantI64(total_strip_value),
            quantI64(total_delta_p * 100.0),
            quantI64(total_delta_g * 100.0),
        };
        hasher.update(std.mem.asBytes(&summary));
    }

    return hasher.final();
}
