const std = @import("std");
const graph = @import("graph.zig");
const modularity = @import("modularity.zig");
const WeightedGraph = graph.WeightedGraph;

pub const LeidenResult = struct {
    num_comms: usize,
    modularity_q: f64,
    levels: u32,
    total_moves: u64,
    total_refines: u64,
    all_connected: bool,
    partition_hash: u64,
};

fn relabelCompact(comm: []u32, alloc: std.mem.Allocator) usize {
    var max_c: u32 = 0;
    for (comm) |c| {
        if (c > max_c) max_c = c;
    }
    const cap = @as(usize, max_c) + 1;
    const remap = alloc.alloc(u32, cap) catch unreachable;
    @memset(remap, std.math.maxInt(u32));
    var next_id: u32 = 0;
    for (comm) |*c_ptr| {
        const c = c_ptr.*;
        if (remap[c] == std.math.maxInt(u32)) {
            remap[c] = next_id;
            next_id += 1;
        }
        c_ptr.* = remap[c];
    }
    return next_id;
}

/// Fast local moving phase using an active-node FIFO queue (Traag et al. 2019).
fn moveNodesFast(
    g: *const WeightedGraph,
    comm: []u32,
    gamma: f64,
    rng: *std.Random.SplitMix64,
    alloc: std.mem.Allocator,
) u64 {
    const n = g.n;
    if (n == 0 or g.two_m <= 0.0) return 0;

    var comm_tot = alloc.alloc(f64, n) catch unreachable;
    @memset(comm_tot, 0.0);
    for (0..n) |u| {
        comm_tot[comm[u]] += g.strength[u];
    }

    // Randomized initial order
    var order = alloc.alloc(u32, n) catch unreachable;
    for (0..n) |i| order[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j: usize = @intCast(rng.next() % (i + 1));
        const tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
    }

    var ring_q = alloc.alloc(u32, n) catch unreachable;
    var in_q = alloc.alloc(u8, n) catch unreachable;
    for (0..n) |idx| {
        ring_q[idx] = order[idx];
        in_q[order[idx]] = 1;
    }

    var q_head: usize = 0;
    var q_count: usize = n;

    var stamp = alloc.alloc(u32, n) catch unreachable;
    @memset(stamp, std.math.maxInt(u32));
    var comm_w = alloc.alloc(f64, n) catch unreachable;
    var touched = alloc.alloc(u32, n) catch unreachable;

    var step_id: u32 = 0;
    var moves: u64 = 0;
    const max_steps: u64 = @as(u64, n) * 16;
    const inv_2m = 1.0 / g.two_m;

    while (q_count > 0 and step_id < max_steps) : (step_id += 1) {
        const u = ring_q[q_head];
        q_head = (q_head + 1) % n;
        q_count -= 1;
        in_q[u] = 0;

        const old_c = comm[u];
        const ku = g.strength[u];

        // Remove u from old_c virtually
        comm_tot[old_c] -= ku;

        var n_touched: usize = 0;
        for (g.offsets[u]..g.offsets[u + 1]) |ei| {
            const v = g.neighbors[ei];
            const cv = comm[v];
            if (stamp[cv] != step_id) {
                stamp[cv] = step_id;
                comm_w[cv] = 0.0;
                touched[n_touched] = cv;
                n_touched += 1;
            }
            comm_w[cv] += g.weights[ei];
        }

        const w_to_old = if (stamp[old_c] == step_id) comm_w[old_c] else 0.0;
        var best_c = old_c;
        var best_gain: f64 = 0.0;
        // Baseline score for staying in old_c (relative to moving into an empty singleton)
        const base_score = w_to_old - gamma * ku * comm_tot[old_c] * inv_2m;

        for (0..n_touched) |k| {
            const cand_c = touched[k];
            if (cand_c == old_c) continue;
            const cand_score = comm_w[cand_c] - gamma * ku * comm_tot[cand_c] * inv_2m;
            const gain = cand_score - base_score;
            if (gain > best_gain + 1e-12 or (@abs(gain - best_gain) <= 1e-12 and gain > 1e-12 and cand_c < best_c)) {
                best_gain = gain;
                best_c = cand_c;
            }
        }

        // Also check moving into an isolated empty community if staying gives negative delta vs singleton
        if (-base_score > best_gain + 1e-12) {
            // Find an empty slot if needed — only move to empty if strictly better
            for (0..n) |cand_empty| {
                if (comm_tot[cand_empty] == 0.0 and @as(u32, @intCast(cand_empty)) != old_c) {
                    best_c = @intCast(cand_empty);
                    best_gain = -base_score;
                    break;
                }
            }
        }

        comm[u] = best_c;
        comm_tot[best_c] += ku;

        if (best_c != old_c) {
            moves += 1;
            for (g.offsets[u]..g.offsets[u + 1]) |ei| {
                const v = g.neighbors[ei];
                if (comm[v] != best_c and in_q[v] == 0) {
                    const tail = (q_head + q_count) % n;
                    ring_q[tail] = v;
                    q_count += 1;
                    in_q[v] = 1;
                }
            }
        }
    }

    return moves;
}

/// Leiden refinement phase: merges singleton sub-communities strictly within their
/// parent Louvain community `parent_comm`, ensuring every sub-community is well-connected
/// and internally connected.
fn refinePartition(
    g: *const WeightedGraph,
    parent_comm: []const u32,
    refined_comm: []u32,
    gamma: f64,
    rng: *std.Random.SplitMix64,
    alloc: std.mem.Allocator,
) u64 {
    const n = g.n;
    const inv_2m = 1.0 / g.two_m;

    // Initialize singleton sub-communities
    for (0..n) |u| refined_comm[u] = @intCast(u);

    var parent_tot = alloc.alloc(f64, n) catch unreachable;
    @memset(parent_tot, 0.0);
    for (0..n) |u| parent_tot[parent_comm[u]] += g.strength[u];

    var ref_tot = alloc.alloc(f64, n) catch unreachable;
    var ref_size = alloc.alloc(u32, n) catch unreachable;
    var ext_in_parent = alloc.alloc(f64, n) catch unreachable;
    var node_in_parent = alloc.alloc(f64, n) catch unreachable;

    for (0..n) |u| {
        ref_tot[u] = g.strength[u];
        ref_size[u] = 1;
        var w_parent: f64 = 0.0;
        const pc = parent_comm[u];
        for (g.offsets[u]..g.offsets[u + 1]) |ei| {
            if (parent_comm[g.neighbors[ei]] == pc) {
                w_parent += g.weights[ei];
            }
        }
        ext_in_parent[u] = w_parent;
        node_in_parent[u] = w_parent;
    }

    var order = alloc.alloc(u32, n) catch unreachable;
    for (0..n) |i| order[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j: usize = @intCast(rng.next() % (i + 1));
        const tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
    }

    var stamp = alloc.alloc(u32, n) catch unreachable;
    @memset(stamp, std.math.maxInt(u32));
    var sub_w = alloc.alloc(f64, n) catch unreachable;
    var touched = alloc.alloc(u32, n) catch unreachable;

    var merges: u64 = 0;

    for (0..n) |step| {
        const v = order[step];
        const rv = refined_comm[v];
        // Only merge nodes that are still singletons
        if (ref_size[rv] != 1) continue;

        const pc = parent_comm[v];
        const kv = g.strength[v];
        // Well-connectedness criterion for singleton v inside parent community pc
        if (node_in_parent[v] + 1e-12 < gamma * kv * (parent_tot[pc] - kv) * inv_2m) {
            continue;
        }

        const sid: u32 = @intCast(step);
        var n_touched: usize = 0;
        for (g.offsets[v]..g.offsets[v + 1]) |ei| {
            const u = g.neighbors[ei];
            if (parent_comm[u] != pc) continue;
            const ru = refined_comm[u];
            if (ru == rv) continue;
            if (stamp[ru] != sid) {
                stamp[ru] = sid;
                sub_w[ru] = 0.0;
                touched[n_touched] = ru;
                n_touched += 1;
            }
            sub_w[ru] += g.weights[ei];
        }

        // Collect well-connected candidate sub-communities with positive merge gain
        var best_ru: u32 = rv;
        var best_gain: f64 = 0.0;
        var cand_buf: [32]u32 = undefined;
        var cand_gains: [32]f64 = undefined;
        var n_cands: usize = 0;

        for (0..n_touched) |k| {
            const ru = touched[k];
            const k_sub = ref_tot[ru];
            // Target sub-community ru must itself be well-connected inside pc
            if (ext_in_parent[ru] + 1e-12 < gamma * k_sub * (parent_tot[pc] - k_sub) * inv_2m) {
                continue;
            }
            const gain = sub_w[ru] - gamma * kv * k_sub * inv_2m;
            if (gain > 1e-12) {
                if (gain > best_gain) {
                    best_gain = gain;
                    best_ru = ru;
                }
                if (n_cands < 32) {
                    cand_buf[n_cands] = ru;
                    cand_gains[n_cands] = gain;
                    n_cands += 1;
                }
            }
        }

        if (n_cands > 0) {
            // Randomized Leiden selection among positive-gain candidates (theta = 0.01)
            var sel = best_ru;
            if (n_cands > 1) {
                var total_p: f64 = 0.0;
                var probs: [32]f64 = undefined;
                for (0..n_cands) |ci| {
                    const p = @exp(@min(20.0, (cand_gains[ci] - best_gain) * 20.0));
                    probs[ci] = p;
                    total_p += p;
                }
                const draw = (@as(f64, @floatFromInt(rng.next() & 0xFFFFFF)) / @as(f64, 0x1000000)) * total_p;
                var cum: f64 = 0.0;
                for (0..n_cands) |ci| {
                    cum += probs[ci];
                    if (draw <= cum) {
                        sel = cand_buf[ci];
                        break;
                    }
                }
            }

            if (sel != rv) {
                const w_v_to_sel = sub_w[sel];
                refined_comm[v] = sel;
                ref_size[rv] = 0;
                ref_size[sel] += 1;
                ref_tot[sel] += kv;
                // Edges from v to sel become internal; edges from v to (pc \ sel) add to ext_in_parent[sel]
                ext_in_parent[sel] = ext_in_parent[sel] + node_in_parent[v] - 2.0 * w_v_to_sel;
                merges += 1;
            }
        }
    }

    return merges;
}

pub fn runLeiden(
    root_graph: *const WeightedGraph,
    gamma: f64,
    seed: u64,
    alloc: std.mem.Allocator,
) LeidenResult {
    var rng = std.Random.SplitMix64.init(seed);
    const n0 = root_graph.n;

    var flat_comm = alloc.alloc(u32, n0) catch unreachable;
    for (0..n0) |i| flat_comm[i] = @intCast(i);

    var cur_g: WeightedGraph = root_graph.*;
    var cur_comm = alloc.alloc(u32, n0) catch unreachable;
    for (0..n0) |i| cur_comm[i] = @intCast(i);

    var levels: u32 = 0;
    var total_moves: u64 = 0;
    var total_refines: u64 = 0;

    while (levels < 12) {
        levels += 1;
        total_moves += moveNodesFast(&cur_g, cur_comm[0..cur_g.n], gamma, &rng, alloc);

        const ref_comm = alloc.alloc(u32, cur_g.n) catch unreachable;
        total_refines += refinePartition(&cur_g, cur_comm[0..cur_g.n], ref_comm, gamma, &rng, alloc);

        const num_ref = relabelCompact(ref_comm, alloc);

        // If refinement did not coarsen further (or collapsed to 1 supernode), stop and map to cur_comm.
        if (num_ref >= cur_g.n or num_ref <= 1) {
            if (levels == 1) {
                @memcpy(flat_comm, cur_comm[0..n0]);
            } else {
                for (0..n0) |u| {
                    flat_comm[u] = cur_comm[flat_comm[u]];
                }
            }
            break;
        }

        // Update flat mapping: original node -> refined supernode in 0..num_ref
        if (levels == 1) {
            @memcpy(flat_comm, ref_comm);
        } else {
            for (0..n0) |u| {
                flat_comm[u] = ref_comm[flat_comm[u]];
            }
        }

        // Preserve parent Louvain community assignment on supernodes!
        var next_comm = alloc.alloc(u32, num_ref) catch unreachable;
        for (0..cur_g.n) |u| {
            next_comm[ref_comm[u]] = cur_comm[u];
        }
        _ = relabelCompact(next_comm, alloc);

        cur_g = cur_g.aggregate(ref_comm, num_ref, alloc);
        cur_comm = next_comm;

        if (levels == 12) {
            for (0..n0) |u| {
                flat_comm[u] = cur_comm[flat_comm[u]];
            }
        }
    }

    // Final local moving polish directly on root_graph, followed by refinement if any moves occurred
    const polish_moves = moveNodesFast(root_graph, flat_comm, gamma, &rng, alloc);
    total_moves += polish_moves;
    if (polish_moves > 0) {
        const polish_ref = alloc.alloc(u32, n0) catch unreachable;
        total_refines += refinePartition(root_graph, flat_comm, polish_ref, gamma, &rng, alloc);
        @memcpy(flat_comm, polish_ref);
    }

    const num_comms = relabelCompact(flat_comm, alloc);
    const q = modularity.computeModularity(root_graph, flat_comm, gamma, alloc);
    const connected = modularity.verifyAllCommunitiesConnected(root_graph, flat_comm, alloc);

    var comm_deg = alloc.alloc(f32, num_comms) catch unreachable;
    @memset(comm_deg, 0.0);
    for (0..n0) |u| {
        comm_deg[flat_comm[u]] += @floatCast(root_graph.strength[u]);
    }
    const simd_h = modularity.simdCommunityProfileHash(comm_deg, num_comms);

    var hasher = std.hash.Wyhash.init(simd_h);
    for (flat_comm) |c| {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, c, .little);
        hasher.update(&b);
    }

    return .{
        .num_comms = num_comms,
        .modularity_q = q,
        .levels = levels,
        .total_moves = total_moves,
        .total_refines = total_refines,
        .all_connected = connected,
        .partition_hash = hasher.final(),
    };
}
