const fx = @import("fx_graph.zig");

pub const ArbCycle = struct {
    found: bool,
    len: usize,
    nodes: [fx.NUM_CCY]usize, // cycle nodes u_0 -> u_1 -> ... -> u_{len-1} -> u_0
    gross_mult: f64,
    profit_bps: f64,
    max_notional_usd: f64,
    profit_usd: f64,
};

pub fn detectArbitrageCycle(g: *const fx.FxGraph) ArbCycle {
    const empty = ArbCycle{
        .found = false,
        .len = 0,
        .nodes = @splat(0),
        .gross_mult = 1.0,
        .profit_bps = 0.0,
        .max_notional_usd = 0.0,
        .profit_usd = 0.0,
    };

    // Multi-source Bellman-Ford (all potentials initialized to 0.0)
    var dist: [fx.NUM_CCY]f64 = @splat(0.0);
    var parent: [fx.NUM_CCY]i32 = @splat(-1);

    for (0..fx.NUM_CCY - 1) |_| {
        var changed = false;
        for (0..fx.NUM_CCY) |u| {
            const du = dist[u];
            for (0..fx.NUM_CCY) |v| {
                const e = g.edges[u][v];
                if (!e.active) continue;
                const cand = du + e.weight;
                if (cand + 1e-12 < dist[v]) {
                    dist[v] = cand;
                    parent[v] = @intCast(u);
                    changed = true;
                }
            }
        }
        if (!changed) return empty;
    }

    // V-th relaxation pass: find most negative relaxation witness
    var witness: i32 = -1;
    var best_slack: f64 = -1e-11;
    for (0..fx.NUM_CCY) |u| {
        const du = dist[u];
        for (0..fx.NUM_CCY) |v| {
            const e = g.edges[u][v];
            if (!e.active) continue;
            const slack = (du + e.weight) - dist[v];
            if (slack < best_slack) {
                best_slack = slack;
                parent[v] = @intCast(u);
                witness = @intCast(v);
            }
        }
    }
    if (witness < 0) return empty;

    // Walk back V steps to guarantee landing inside the negative cycle
    var curr: usize = @intCast(witness);
    for (0..fx.NUM_CCY) |_| {
        const p = parent[curr];
        if (p < 0) return empty;
        curr = @intCast(p);
    }

    // Record reverse cycle until returning to curr
    var rev: [fx.NUM_CCY]usize = undefined;
    var rev_len: usize = 0;
    const start = curr;
    while (true) {
        if (rev_len >= fx.NUM_CCY) return empty;
        rev[rev_len] = curr;
        rev_len += 1;
        const p = parent[curr];
        if (p < 0) return empty;
        curr = @intCast(p);
        if (curr == start) break;
    }
    if (rev_len < 2) return empty;

    // Reverse to forward cycle order u_0 -> u_1 -> ... -> u_{len-1} -> u_0
    var res = empty;
    res.len = rev_len;
    for (0..rev_len) |i| {
        res.nodes[i] = rev[rev_len - 1 - i];
    }

    // Verify true multiplicative return > 1.0 + eps and compute bottleneck USD liquidity
    var mult: f64 = 1.0;
    var min_cap: f64 = 1e18;
    for (0..rev_len) |i| {
        const u = res.nodes[i];
        const v = res.nodes[(i + 1) % rev_len];
        const e = g.edges[u][v];
        if (!e.active) return empty;
        mult *= e.rate;
        if (e.cap_usd < min_cap) min_cap = e.cap_usd;
    }

    if (mult <= 1.0 + 1e-7) return empty;

    res.found = true;
    res.gross_mult = mult;
    res.profit_bps = (mult - 1.0) * 10_000.0;
    res.max_notional_usd = min_cap;
    res.profit_usd = min_cap * (mult - 1.0);
    return res;
}

pub fn executeAndDampenCycle(g: *fx.FxGraph, cyc: *const ArbCycle) void {
    // Dampen the mispriced cycle by compressing the widest/mispriced leg back to no-arb
    if (!cyc.found or cyc.len < 2) return;
    var best_i: usize = 0;
    var best_ratio: f64 = -1.0;
    for (0..cyc.len) |i| {
        const u = cyc.nodes[i];
        const v = cyc.nodes[(i + 1) % cyc.len];
        const fair_cross = g.fair_usd[u] / g.fair_usd[v];
        const ratio = g.edges[u][v].rate / fair_cross;
        if (ratio > best_ratio) {
            best_ratio = ratio;
            best_i = i;
        }
    }
    const bu = cyc.nodes[best_i];
    const bv = cyc.nodes[(best_i + 1) % cyc.len];
    const damped_rate = g.edges[bu][bv].rate / (cyc.gross_mult * 1.0002);
    const rem_cap = @max(50_000.0, g.edges[bu][bv].cap_usd * 0.65);
    g.setQuote(bu, bv, damped_rate, rem_cap);
}
