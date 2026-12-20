const fx = @import("fx_graph.zig");
const bf = @import("bellman_ford.zig");

var g_graph: fx.FxGraph = undefined;

fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn quantizeF64(x: f64) u64 {
    const q: i64 = @intFromFloat(@round(x * 1_000_000.0));
    return @bitCast(q);
}

fn verifyArbitrageKat() u64 {
    // 1. Consistent baseline graph with bid-ask spreads must have ZERO arbitrage cycles
    g_graph.initBaseline();
    const clean = bf.detectArbitrageCycle(&g_graph);
    if (clean.found) return 0xDEAD_1001;

    // 2. Inject exact 3-hop triangular arbitrage: USD(0) -> EUR(1) -> JPY(2) -> USD(0)
    //    Skew EUR->JPY (+22 bps) while keeping USD->EUR and JPY->USD at -1.0 bps (better than -1.8 bps baseline)
    //    and widening JPY->EUR (-35 bps) so USD->EUR->JPY->USD is the unique negative cycle.
    const r01 = (g_graph.fair_usd[0] / g_graph.fair_usd[1]) * 0.9999;
    const r12 = (g_graph.fair_usd[1] / g_graph.fair_usd[2]) * 1.0022;
    const r20 = (g_graph.fair_usd[2] / g_graph.fair_usd[0]) * 0.9999;
    g_graph.setQuote(0, 1, r01, 500_000.0);
    g_graph.setQuote(1, 0, (g_graph.fair_usd[1] / g_graph.fair_usd[0]) * 0.9965, 500_000.0);
    g_graph.setQuote(1, 2, r12, 300_000.0);
    g_graph.setQuote(2, 1, (g_graph.fair_usd[2] / g_graph.fair_usd[1]) * 0.9965, 300_000.0);
    g_graph.setQuote(2, 0, r20, 400_000.0);
    g_graph.setQuote(0, 2, (g_graph.fair_usd[0] / g_graph.fair_usd[2]) * 0.9965, 400_000.0);

    const tri = bf.detectArbitrageCycle(&g_graph);
    if (!tri.found) return 0xDEAD_1002;
    if (tri.len != 3) return 0xDEAD_1003;
    const expected_mult = r01 * r12 * r20;
    if (@abs(tri.gross_mult - expected_mult) > 1e-9) return 0xDEAD_1004;
    if (@abs(tri.max_notional_usd - 300_000.0) > 1e-6) return 0xDEAD_1005;

    bf.executeAndDampenCycle(&g_graph, &tri);
    const after = bf.detectArbitrageCycle(&g_graph);
    if (after.found) return 0xDEAD_1006;

    // 3. Inject 4-hop cycle: EUR(1) -> GBP(3) -> CHF(4) -> AUD(6) -> EUR(1)
    //    Ensure no 2-hop/3-hop shortcut through other nodes beats the 4-hop cycle
    const ring = [_]usize{ 1, 3, 4, 6 };
    for (0..fx.NUM_CCY) |x| {
        for (ring) |c| {
            if (x != c and g_graph.edges[c][x].active) {
                g_graph.setQuote(c, x, (g_graph.fair_usd[c] / g_graph.fair_usd[x]) * 0.9940, 200_000.0);
            }
            if (x != c and g_graph.edges[x][c].active) {
                g_graph.setQuote(x, c, (g_graph.fair_usd[x] / g_graph.fair_usd[c]) * 0.9940, 200_000.0);
            }
        }
    }
    g_graph.setQuote(1, 3, (g_graph.fair_usd[1] / g_graph.fair_usd[3]) * 1.0018, 250_000.0);
    g_graph.setQuote(3, 4, (g_graph.fair_usd[3] / g_graph.fair_usd[4]) * 1.0016, 220_000.0);
    g_graph.setQuote(4, 6, (g_graph.fair_usd[4] / g_graph.fair_usd[6]) * 1.0015, 180_000.0);
    g_graph.setQuote(6, 1, (g_graph.fair_usd[6] / g_graph.fair_usd[1]) * 1.0014, 210_000.0);

    const quad = bf.detectArbitrageCycle(&g_graph);
    if (!quad.found) return 0xDEAD_1007;
    if (quad.len != 4 or quad.profit_bps < 60.0) return 0xDEAD_1008;
    if (@abs(quad.max_notional_usd - 180_000.0) > 1e-6) return 0xDEAD_1009;

    return 0;
}

export fn benchmark() u64 {
    const kat_err = verifyArbitrageKat();
    if (kat_err != 0) return kat_err;

    g_graph.initBaseline();
    var rng: u64 = 0x2026_1218_0601;
    var h: u64 = 14695981039346656037;
    var total_cycles: u64 = 0;
    var total_profit_usd: f64 = 0.0;

    for (0..64) |tick| {
        // Apply random market quote updates across 12 currency pairs
        for (0..12) |_| {
            const u: usize = @intCast(splitmix64(&rng) % fx.NUM_CCY);
            var v: usize = @intCast(splitmix64(&rng) % fx.NUM_CCY);
            if (u == v) v = (v + 1) % fx.NUM_CCY;
            if (!g_graph.edges[u][v].active) continue;

            const jitter_bps = (@as(f64, @floatFromInt(splitmix64(&rng) % 70)) - 30.0) * 0.1; // [-3.0, +3.9] bps
            const fair_cross = g_graph.fair_usd[u] / g_graph.fair_usd[v];
            const new_rate = fair_cross * (1.0 + jitter_bps * 1e-4);
            const cap = 150_000.0 + @as(f64, @floatFromInt(splitmix64(&rng) % 900_000));
            g_graph.setQuote(u, v, new_rate, cap);
        }

        // Every 3rd tick, inject a structured 3-hop or 4-hop or 5-hop dislocation
        if (tick % 3 == 0) {
            const k_len: usize = 3 + (tick % 3); // 3, 4, or 5 currencies
            var path: [5]usize = undefined;
            const base: usize = @intCast(splitmix64(&rng) % fx.NUM_CCY);
            for (0..k_len) |i| {
                path[i] = (base + i * 5) % fx.NUM_CCY;
            }
            for (0..k_len) |i| {
                const u = path[i];
                const v = path[(i + 1) % k_len];
                const bump = 1.0 + 0.0014 + 0.0002 * @as(f64, @floatFromInt(i));
                const cap = 120_000.0 + 40_000.0 * @as(f64, @floatFromInt((tick + i) % 5));
                g_graph.setQuote(u, v, (g_graph.fair_usd[u] / g_graph.fair_usd[v]) * bump, cap);
            }
        }

        // Scan and execute up to 4 arbitrage cycles per tick
        var round: usize = 0;
        while (round < 4) : (round += 1) {
            const cyc = bf.detectArbitrageCycle(&g_graph);
            if (!cyc.found) break;
            total_cycles += 1;
            total_profit_usd += cyc.profit_usd;
            h = fnv64(h, @as(u64, cyc.len));
            h = fnv64(h, quantizeF64(cyc.profit_bps));
            h = fnv64(h, quantizeF64(cyc.profit_usd));
            for (0..cyc.len) |i| {
                h = fnv64(h, @as(u64, cyc.nodes[i]));
            }
            bf.executeAndDampenCycle(&g_graph, &cyc);
        }
    }

    if (total_cycles < 20) return 0xDEAD_0002;
    h = fnv64(h, total_cycles);
    h = fnv64(h, quantizeF64(total_profit_usd));
    return h;
}
