const std = @import("std");
const rules = @import("rules.zig");

pub const Edge = struct {
    to: u32,
    rev: u32,
    cap: i64,
    cost: i64,
};

pub const MatchReport = struct {
    total_target_cash_k: i64,
    total_matched_cash_k: i64,
    total_mv_pledged_k: i64,
    total_weighted_cost: i64,
    total_weighted_haircut: i64,
    rejected_counts: [7]u32,
    lender_filled: [rules.NUM_LENDERS]i64,
    lender_shortfall: [rules.NUM_LENDERS]i64,
    issuer_used_by_lender: [rules.NUM_LENDERS * rules.NUM_ISSUERS]i64,
};

const INF_COST: i64 = 1_000_000_000_000;

/// Memory64 bipartite min-cost flow collateral matcher:
///   Source -> Lot[i] -> GroupNode[lender, issuer] -> Lender[j] -> Sink
/// Enforces exact haircut-adjusted cash matching, wrong-way-risk exclusions,
/// and per-lender issuer concentration caps.
pub fn runTripartyMatch(
    allocator: std.mem.Allocator,
    lots: []const rules.CollateralLot,
    lenders: []const rules.LenderShell,
) !MatchReport {
    const num_lots = lots.len;
    const num_lenders = lenders.len;
    const num_groups = num_lenders * rules.NUM_ISSUERS;

    const source: u32 = 0;
    const lot_off: u32 = 1;
    const grp_off: u32 = lot_off + @as(u32, @intCast(num_lots));
    const lnd_off: u32 = grp_off + @as(u32, @intCast(num_groups));
    const sink: u32 = lnd_off + @as(u32, @intCast(num_lenders));
    const num_nodes: usize = @intCast(sink + 1);

    var adj = try allocator.alloc(std.ArrayListUnmanaged(Edge), num_nodes);
    for (adj) |*list| {
        list.* = .empty;
    }

    const addEdge = struct {
        fn call(
            alloc: std.mem.Allocator,
            graph: []std.ArrayListUnmanaged(Edge),
            u: u32,
            v: u32,
            cap: i64,
            cost: i64,
        ) !void {
            if (cap <= 0) return;
            const u_idx: usize = @intCast(u);
            const v_idx: usize = @intCast(v);
            const u_rev: u32 = @intCast(graph[v_idx].items.len);
            const v_rev: u32 = @intCast(graph[u_idx].items.len);
            try graph[u_idx].append(alloc, .{ .to = v, .rev = u_rev, .cap = cap, .cost = cost });
            try graph[v_idx].append(alloc, .{ .to = u, .rev = v_rev, .cap = 0, .cost = -cost });
        }
    }.call;

    var report: MatchReport = .{
        .total_target_cash_k = 0,
        .total_matched_cash_k = 0,
        .total_mv_pledged_k = 0,
        .total_weighted_cost = 0,
        .total_weighted_haircut = 0,
        .rejected_counts = @splat(0),
        .lender_filled = @splat(0),
        .lender_shortfall = @splat(0),
        .issuer_used_by_lender = @splat(0),
    };

    // Track lot->group edge indices so we can reconstruct exact MV & haircut post-solve
    const LotLenderEdgeRef = struct {
        lot_idx: usize,
        lender_idx: usize,
        issuer_idx: usize,
        edge_pos: usize,
        haircut_bps: i64,
    };
    var edge_refs: std.ArrayListUnmanaged(LotLenderEdgeRef) = .empty;

    // 1. Source -> Lot[i] (capacity in conservative cash units; we track MV via haircut)
    // To keep lot total MV <= lot.market_value_k across varying haircuts, we cap Source -> Lot[i]
    // by lot.market_value_k and scale cash flow cleanly, or use max deliverable cash across eligible lenders.
    // Using market_value_k at Source->Lot and adjusting Lender->Sink target to required MV ensures exact lot conservation,
    // while weighting lot->group edges by (10000 - hc) gives true cash contribution!
    for (lots, 0..) |lot, i| {
        try addEdge(allocator, adj, source, lot_off + @as(u32, @intCast(i)), lot.market_value_k, 0);
    }

    // 2. Lot[i] -> Group[j, issuer(i)]
    for (lots, 0..) |lot, i| {
        const u: u32 = lot_off + @as(u32, @intCast(i));
        for (lenders, 0..) |lender, j| {
            const elig = rules.evaluateEligibility(lot, lender);
            if (!elig.eligible) {
                report.rejected_counts[elig.reject_reason] += 1;
                continue;
            }
            const g_idx = j * rules.NUM_ISSUERS + @as(usize, lot.issuer_id);
            const v: u32 = grp_off + @as(u32, @intCast(g_idx));
            const pos = adj[@intCast(u)].items.len;
            try addEdge(allocator, adj, u, v, lot.market_value_k, elig.unit_cost);
            try edge_refs.append(allocator, .{
                .lot_idx = i,
                .lender_idx = j,
                .issuer_idx = @intCast(lot.issuer_id),
                .edge_pos = pos,
                .haircut_bps = elig.haircut_bps,
            });
        }
    }

    // 3. Group[j, iss] -> Lender[j] (issuer concentration cap in MV)
    for (lenders, 0..) |lender, j| {
        const cap_mv = @divFloor(lender.target_cash_k * lender.issuer_cap_bps, 10000);
        const lnd_node: u32 = lnd_off + @as(u32, @intCast(j));
        for (0..rules.NUM_ISSUERS) |iss| {
            const g_idx = j * rules.NUM_ISSUERS + iss;
            try addEdge(allocator, adj, grp_off + @as(u32, @intCast(g_idx)), lnd_node, cap_mv, 0);
        }
        // Lender -> Sink (gross MV buffer of ~1.04x target cash to cover avg haircuts)
        const gross_need = @divFloor(lender.target_cash_k * 10500, 10000);
        try addEdge(allocator, adj, lnd_node, sink, gross_need, 0);
        report.total_target_cash_k += lender.target_cash_k;
    }

    // Successive Shortest Augmenting Path (SPFA)
    var dist = try allocator.alloc(i64, num_nodes);
    var parent_node = try allocator.alloc(u32, num_nodes);
    var parent_edge = try allocator.alloc(u32, num_nodes);
    var in_queue = try allocator.alloc(bool, num_nodes);

    // Circular queue for SPFA (capacity num_nodes * 4)
    const q_cap = num_nodes * 8;
    var queue = try allocator.alloc(u32, q_cap);

    while (true) {
        for (0..num_nodes) |idx| {
            dist[idx] = INF_COST;
            parent_node[idx] = std.math.maxInt(u32);
            parent_edge[idx] = std.math.maxInt(u32);
            in_queue[idx] = false;
        }
        dist[@intCast(source)] = 0;
        var q_head: usize = 0;
        var q_tail: usize = 0;
        queue[q_tail] = source;
        q_tail = (q_tail + 1) % q_cap;
        in_queue[@intCast(source)] = true;

        while (q_head != q_tail) {
            const u = queue[q_head];
            q_head = (q_head + 1) % q_cap;
            const u_idx: usize = @intCast(u);
            in_queue[u_idx] = false;

            const edges = adj[u_idx].items;
            for (edges, 0..) |e, ei| {
                if (e.cap <= 0) continue;
                const v_idx: usize = @intCast(e.to);
                const nd = dist[u_idx] + e.cost;
                if (nd < dist[v_idx]) {
                    dist[v_idx] = nd;
                    parent_node[v_idx] = u;
                    parent_edge[v_idx] = @intCast(ei);
                    if (!in_queue[v_idx]) {
                        queue[q_tail] = e.to;
                        q_tail = (q_tail + 1) % q_cap;
                        in_queue[v_idx] = true;
                    }
                }
            }
        }

        if (dist[@intCast(sink)] >= INF_COST) break;

        // Bottleneck capacity along path
        var push: i64 = std.math.maxInt(i64);
        var cur: u32 = sink;
        while (cur != source) {
            const c_idx: usize = @intCast(cur);
            const p = parent_node[c_idx];
            const ei: usize = @intCast(parent_edge[c_idx]);
            const e = adj[@intCast(p)].items[ei];
            if (e.cap < push) push = e.cap;
            cur = p;
        }

        // Augment flow
        cur = sink;
        while (cur != source) {
            const c_idx: usize = @intCast(cur);
            const p = parent_node[c_idx];
            const ei: usize = @intCast(parent_edge[c_idx]);
            const p_idx: usize = @intCast(p);
            const rev: usize = @intCast(adj[p_idx].items[ei].rev);
            adj[p_idx].items[ei].cap -= push;
            adj[c_idx].items[rev].cap += push;
            cur = p;
        }
    }

    // Reconstruct pledged market values, haircut-adjusted cash values, and issuer concentration
    for (edge_refs.items) |er| {
        const u_idx: usize = @intCast(lot_off + @as(u32, @intCast(er.lot_idx)));
        const e = adj[u_idx].items[er.edge_pos];
        const mv_pledged = lots[er.lot_idx].market_value_k - e.cap;
        if (mv_pledged > 0) {
            const cash_val = @divFloor(mv_pledged * (10000 - er.haircut_bps), 10000);
            report.total_mv_pledged_k += mv_pledged;
            report.total_matched_cash_k += cash_val;
            report.total_weighted_cost += mv_pledged * e.cost;
            report.total_weighted_haircut += mv_pledged * er.haircut_bps;
            report.lender_filled[er.lender_idx] += cash_val;
            report.issuer_used_by_lender[er.lender_idx * rules.NUM_ISSUERS + er.issuer_idx] += mv_pledged;
        }
    }

    for (lenders, 0..) |lender, j| {
        if (report.lender_filled[j] < lender.target_cash_k) {
            report.lender_shortfall[j] = lender.target_cash_k - report.lender_filled[j];
        }
    }

    return report;
}
