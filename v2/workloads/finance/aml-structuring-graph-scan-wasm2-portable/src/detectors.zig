const std = @import("std");
const types = @import("types.zig");
const graph_mod = @import("graph_csr.zig");

const NUM_ACCOUNTS = types.NUM_ACCOUNTS;
const CTR_THRESHOLD_CENTS = types.CTR_THRESHOLD_CENTS;
const SMURF_LOW_CENTS = types.SMURF_LOW_CENTS;
const WINDOW_24H_SEC = types.WINDOW_24H_SEC;
const WINDOW_48H_SEC = types.WINDOW_48H_SEC;
const AccountRisk = types.AccountRisk;
const AlertSummary = types.AlertSummary;
const CsrEdge = types.CsrEdge;
const TemporalMultigraph = graph_mod.TemporalMultigraph;

const RiskEntry = struct {
    acct: u32,
    score: u64,
};

pub const DetectorWorkspace = struct {
    risks: [NUM_ACCOUNTS]AccountRisk,
    flagged: [NUM_ACCOUNTS]RiskEntry,
    // Reusable scratch buffers for gather-scatter & peel/cycle traversal
    visit_stamp: [NUM_ACCOUNTS]u32,
    mule_sum: [NUM_ACCOUNTS]i64,
    mule_cnt: [NUM_ACCOUNTS]u32,
    stamp: u32,

    pub fn reset(self: *DetectorWorkspace) void {
        @memset(&self.risks, .{
            .smurf_in = 0,
            .smurf_out = 0,
            .gather_scatter = 0,
            .peel_chain = 0,
            .cycle_hits = 0,
            .total_score = 0,
            .volume_cents = 0,
        });
        @memset(&self.visit_stamp, 0);
        @memset(&self.mule_sum, 0);
        @memset(&self.mule_cnt, 0);
        self.stamp = 1;
    }

    inline fn nextStamp(self: *DetectorWorkspace) u32 {
        self.stamp +%= 1;
        if (self.stamp == 0) {
            @memset(&self.visit_stamp, 0);
            self.stamp = 1;
        }
        return self.stamp;
    }
};

fn scanStructuringSlice(edges: []const CsrEdge) struct { hits: u32, burst_sum: i64 } {
    if (edges.len < 4) return .{ .hits = 0, .burst_sum = 0 };
    var left: usize = 0;
    var sub_cnt: u32 = 0;
    var sub_sum: i64 = 0;
    var max_cnt: u32 = 0;
    var best_sum: i64 = 0;

    for (edges, 0..) |e, right| {
        if (e.amount >= SMURF_LOW_CENTS and e.amount < CTR_THRESHOLD_CENTS) {
            sub_cnt += 1;
            sub_sum += e.amount;
        }
        while (left <= right and e.ts - edges[left].ts > WINDOW_24H_SEC) {
            const le = edges[left];
            if (le.amount >= SMURF_LOW_CENTS and le.amount < CTR_THRESHOLD_CENTS) {
                sub_cnt -= 1;
                sub_sum -= le.amount;
            }
            left += 1;
        }
        if (sub_cnt >= 5 and sub_sum >= 3 * CTR_THRESHOLD_CENTS) {
            if (sub_cnt > max_cnt) {
                max_cnt = sub_cnt;
                best_sum = sub_sum;
            }
        }
    }
    return .{ .hits = max_cnt, .burst_sum = best_sum };
}

fn tracePeelChain(g: *const TemporalMultigraph, start_node: u32, start_edge: CsrEdge) u32 {
    var cur = start_edge.neighbor;
    var cur_ts = start_edge.ts;
    var cur_amt = start_edge.amount;
    var depth: u32 = 1;
    var visited: [14]u32 = undefined;
    visited[0] = start_node;
    visited[1] = cur;

    while (depth < 12) {
        const out = g.outSlice(cur);
        var idx = TemporalMultigraph.lowerBoundTs(out, cur_ts + 1);
        var found_next = false;
        var next_edge: CsrEdge = undefined;

        while (idx < out.len) : (idx += 1) {
            const cand = out[idx];
            if (cand.ts - cur_ts > 36_000) break;
            // Peel retention band: 94.0% .. 99.5% of incoming amount
            const lo = @divTrunc(cur_amt * 940, 1000);
            const hi = @divTrunc(cur_amt * 995, 1000);
            if (cand.amount >= lo and cand.amount <= hi) {
                var seen = false;
                for (0..depth + 1) |k| {
                    if (visited[k] == cand.neighbor) {
                        seen = true;
                        break;
                    }
                }
                if (!seen) {
                    next_edge = cand;
                    found_next = true;
                    break;
                }
            }
        }
        if (!found_next) break;
        depth += 1;
        visited[depth] = next_edge.neighbor;
        cur = next_edge.neighbor;
        cur_ts = next_edge.ts;
        cur_amt = next_edge.amount;
    }
    return depth;
}

fn findTemporalCycles(
    g: *const TemporalMultigraph,
    root: u32,
    cur: u32,
    last_ts: u32,
    init_amt: i64,
    cur_amt: i64,
    depth: u32,
    path: *[6]u32,
) u32 {
    var hits: u32 = 0;
    const out = g.outSlice(cur);
    var idx = TemporalMultigraph.lowerBoundTs(out, last_ts + 1);
    var steps: usize = 0;
    while (idx < out.len and steps < 24) : ({
        idx += 1;
        steps += 1;
    }) {
        const e = out[idx];
        if (e.ts - last_ts > 20_000) break;
        // Conservation check: each hop keeps >= 90% of current value
        if (e.amount < @divTrunc(cur_amt * 90, 100) or e.amount > @divTrunc(cur_amt * 105, 100)) continue;

        if (e.neighbor == root) {
            if (depth >= 2 and e.amount >= @divTrunc(init_amt * 85, 100)) {
                hits += 1;
            }
            continue;
        }
        // Canonical cycle symmetry breaking: only visit vertices > root
        if (e.neighbor <= root or depth >= 4) continue;

        var in_path = false;
        for (0..depth + 1) |k| {
            if (path[k] == e.neighbor) {
                in_path = true;
                break;
            }
        }
        if (in_path) continue;

        path[depth + 1] = e.neighbor;
        hits += findTemporalCycles(g, root, e.neighbor, e.ts, init_amt, e.amount, depth + 1, path);
    }
    return hits;
}

fn riskGreater(_: void, a: RiskEntry, b: RiskEntry) bool {
    if (a.score != b.score) return a.score > b.score;
    return a.acct < b.acct;
}

pub fn runAllDetectors(g: *const TemporalMultigraph, ws: *DetectorWorkspace) AlertSummary {
    var summary = AlertSummary{
        .smurf_in_alerts = 0,
        .smurf_out_alerts = 0,
        .gather_scatter_alerts = 0,
        .peel_chains_detected = 0,
        .max_peel_hops = 0,
        .cycles_detected = 0,
        .flagged_accounts = 0,
        .top_risk_hash = 0,
    };

    // -------------------------------------------------------------------------
    // Pass 1: Sub-threshold Smurfing / Structuring (Forward & Reverse CSR)
    // -------------------------------------------------------------------------
    for (0..NUM_ACCOUNTS) |v_idx| {
        const v: u32 = @intCast(v_idx);
        const in_edges = g.inSlice(v);
        const out_edges = g.outSlice(v);

        var vol: i64 = 0;
        for (in_edges) |e| vol += e.amount;
        for (out_edges) |e| vol += e.amount;
        ws.risks[v].volume_cents = vol;

        const sm_in = scanStructuringSlice(in_edges);
        if (sm_in.hits > 0) {
            ws.risks[v].smurf_in = sm_in.hits;
            ws.risks[v].total_score += @as(u64, sm_in.hits) * 1_200 + @as(u64, @intCast(@divTrunc(sm_in.burst_sum, 100_000)));
            summary.smurf_in_alerts += 1;
        }

        const sm_out = scanStructuringSlice(out_edges);
        if (sm_out.hits > 0) {
            ws.risks[v].smurf_out = sm_out.hits;
            ws.risks[v].total_score += @as(u64, sm_out.hits) * 1_000;
            summary.smurf_out_alerts += 1;
        }
    }

    // -------------------------------------------------------------------------
    // Pass 2: 2-Hop Causal Gather-Scatter (Fan-out -> Shell Mules -> Beneficiary)
    // -------------------------------------------------------------------------
    for (0..NUM_ACCOUNTS) |v_idx| {
        const origin: u32 = @intCast(v_idx);
        const out1 = g.outSlice(origin);
        if (out1.len < 5 or out1.len > 64) continue;

        const st = ws.nextStamp();
        var touched_cnt: usize = 0;
        var touched: [64]u32 = undefined;

        for (out1) |e1| {
            if (e1.amount < 100_000) continue;
            const out2 = g.outSlice(e1.neighbor);
            if (out2.len == 0 or out2.len > 32) continue;

            var j = TemporalMultigraph.lowerBoundTs(out2, e1.ts + 1);
            while (j < out2.len) : (j += 1) {
                const e2 = out2[j];
                if (e2.ts - e1.ts > WINDOW_48H_SEC) break;
                if (e2.neighbor == origin) continue;
                const lo = @divTrunc(e1.amount * 88, 100);
                const hi = @divTrunc(e1.amount * 102, 100);
                if (e2.amount < lo or e2.amount > hi) continue;

                const dest = e2.neighbor;
                if (ws.visit_stamp[dest] != st) {
                    ws.visit_stamp[dest] = st;
                    ws.mule_sum[dest] = 0;
                    ws.mule_cnt[dest] = 0;
                    if (touched_cnt < 64) {
                        touched[touched_cnt] = dest;
                        touched_cnt += 1;
                    }
                }
                ws.mule_sum[dest] += e2.amount;
                ws.mule_cnt[dest] += 1;
            }
        }

        for (0..touched_cnt) |ti| {
            const dest = touched[ti];
            if (ws.mule_cnt[dest] >= 5 and ws.mule_sum[dest] >= 4 * CTR_THRESHOLD_CENTS) {
                ws.risks[origin].gather_scatter += 1;
                ws.risks[dest].gather_scatter += 1;
                ws.risks[origin].total_score += @as(u64, ws.mule_cnt[dest]) * 1_500;
                ws.risks[dest].total_score += @as(u64, ws.mule_cnt[dest]) * 1_500;
                summary.gather_scatter_alerts += 1;
            }
        }
    }

    // -------------------------------------------------------------------------
    // Pass 3: Multi-Hop Peel Chains (High-value linear chains peeling 0.5..6%)
    // -------------------------------------------------------------------------
    for (0..NUM_ACCOUNTS) |v_idx| {
        const v: u32 = @intCast(v_idx);
        const out = g.outSlice(v);
        if (out.len == 0 or out.len > 16) continue;
        // Skip nodes that look like continuation hops to avoid redundant prefix scans
        const inc = g.inSlice(v);
        if (inc.len > 0 and inc[0].amount >= 5_000_000) continue;

        for (out) |e| {
            if (e.amount < 10_000_000) continue;
            const hops = tracePeelChain(g, v, e);
            if (hops >= 5) {
                ws.risks[v].peel_chain += hops;
                ws.risks[v].total_score += @as(u64, hops) * 2_200;
                summary.peel_chains_detected += 1;
                if (hops > summary.max_peel_hops) summary.max_peel_hops = hops;
            }
        }
    }

    // -------------------------------------------------------------------------
    // Pass 4: Temporal Directed Round-Trip Cycles (3 <= L <= 5)
    // -------------------------------------------------------------------------
    for (0..NUM_ACCOUNTS) |v_idx| {
        const root: u32 = @intCast(v_idx);
        const out = g.outSlice(root);
        if (out.len == 0 or out.len > 24) continue;
        for (out) |e| {
            if (e.neighbor <= root or e.amount < 1_000_000) continue;
            var path: [6]u32 = .{ root, e.neighbor, 0, 0, 0, 0 };
            const cyc_hits = findTemporalCycles(g, root, e.neighbor, e.ts, e.amount, e.amount, 1, &path);
            if (cyc_hits > 0) {
                ws.risks[root].cycle_hits += cyc_hits;
                ws.risks[root].total_score += @as(u64, cyc_hits) * 2_500;
                summary.cycles_detected += cyc_hits;
            }
        }
    }

    // -------------------------------------------------------------------------
    // Rank top 128 highest-risk accounts and hash with Blake3 + Wyhash
    // -------------------------------------------------------------------------
    var fcount: usize = 0;
    for (0..NUM_ACCOUNTS) |v_idx| {
        const sc = ws.risks[v_idx].total_score;
        if (sc > 0) {
            ws.flagged[fcount] = .{ .acct = @intCast(v_idx), .score = sc };
            fcount += 1;
        }
    }
    summary.flagged_accounts = fcount;
    if (fcount > 1) {
        std.sort.pdq(RiskEntry, ws.flagged[0..fcount], {}, riskGreater);
    }

    var b3 = std.crypto.hash.Blake3.init(.{});
    const top_n = @min(fcount, 128);
    for (0..top_n) |i| {
        const ent = ws.flagged[i];
        const r = ws.risks[ent.acct];
        var rec: [4]u64 = .{
            ent.acct,
            ent.score,
            (@as(u64, r.smurf_in) << 32) | @as(u64, r.gather_scatter),
            (@as(u64, r.peel_chain) << 32) | @as(u64, r.cycle_hits),
        };
        b3.update(std.mem.asBytes(&rec));
    }
    var digest: [32]u8 = undefined;
    b3.final(&digest);
    summary.top_risk_hash = std.hash.Wyhash.hash(0x9e3779b97f4a7c15, &digest);
    return summary;
}
