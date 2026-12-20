const std = @import("std");

pub const Edge = struct {
    u: u32,
    v: u32,
};

pub const Graph = struct {
    n: usize,
    m: usize,
    edges: []Edge,
    row_ptr: []u32,
    col_to: []u32,
    col_eid: []u32,
};

pub const Ear = struct {
    id: u32,
    start_v: u32,
    end_v: u32,
    is_cycle: bool,
    vert_offset: u32,
    vert_len: u32,
    edge_count: u32,
};

pub const EarDecomposition = struct {
    ears: []Ear,
    ear_verts: []u32,
    edge_ear_id: []i32,
    vert_ear_id: []i32,
    st_num: []u32,
    s_node: u32,
    t_node: u32,
};

const BackEdge = struct {
    anc_tin: u32,
    desc_tin: u32,
    anc: u32,
    desc: u32,
    eid: u32,
};

pub fn buildGraph(alloc: std.mem.Allocator, n: usize, raw_edges: []const Edge) !Graph {
    // Deduplicate undirected edges and strip self-loops
    const pair_buf = try alloc.alloc(u64, raw_edges.len);
    var unique_cnt: usize = 0;
    for (raw_edges) |e| {
        if (e.u == e.v or e.u >= n or e.v >= n) continue;
        const a = @min(e.u, e.v);
        const b = @max(e.u, e.v);
        pair_buf[unique_cnt] = (@as(u64, a) << 32) | @as(u64, b);
        unique_cnt += 1;
    }
    std.sort.pdq(u64, pair_buf[0..unique_cnt], {}, std.sort.asc(u64));

    var m: usize = 0;
    for (0..unique_cnt) |i| {
        if (i == 0 or pair_buf[i] != pair_buf[i - 1]) {
            pair_buf[m] = pair_buf[i];
            m += 1;
        }
    }

    const edges = try alloc.alloc(Edge, m);
    const deg = try alloc.alloc(u32, n);
    @memset(deg, 0);

    for (0..m) |i| {
        const u: u32 = @intCast(pair_buf[i] >> 32);
        const v: u32 = @intCast(pair_buf[i] & 0xFFFF_FFFF);
        edges[i] = .{ .u = u, .v = v };
        deg[u] += 1;
        deg[v] += 1;
    }

    const row_ptr = try alloc.alloc(u32, n + 1);
    var off: u32 = 0;
    for (0..n) |i| {
        row_ptr[i] = off;
        off += deg[i];
    }
    row_ptr[n] = off;

    const col_to = try alloc.alloc(u32, 2 * m);
    const col_eid = try alloc.alloc(u32, 2 * m);
    const cur = try alloc.alloc(u32, n);
    @memcpy(cur, row_ptr[0..n]);

    for (0..m) |eid| {
        const e = edges[eid];
        const pu = cur[e.u];
        cur[e.u] = pu + 1;
        col_to[pu] = e.v;
        col_eid[pu] = @intCast(eid);

        const pv = cur[e.v];
        cur[e.v] = pv + 1;
        col_to[pv] = e.u;
        col_eid[pv] = @intCast(eid);
    }

    return Graph{
        .n = n,
        .m = m,
        .edges = edges,
        .row_ptr = row_ptr,
        .col_to = col_to,
        .col_eid = col_eid,
    };
}

/// Computes an Open Ear Decomposition via Schmidt's DFS chain decomposition,
/// verifies 2-vertex-connectivity and all open-ear invariants, and builds a valid
/// bipolar st-numbering from the ear list.
pub fn computeOpenEarDecomposition(alloc: std.mem.Allocator, g: *const Graph) !?EarDecomposition {
    const n = g.n;
    const m = g.m;
    if (n < 3 or m < n) return null;

    const tin = try alloc.alloc(i32, n);
    const low = try alloc.alloc(i32, n);
    const parent = try alloc.alloc(i32, n);
    const parent_eid = try alloc.alloc(i32, n);
    const is_tree_edge = try alloc.alloc(bool, m);
    @memset(tin, -1);
    @memset(low, 0);
    @memset(parent, -1);
    @memset(parent_eid, -1);
    @memset(is_tree_edge, false);

    // Iterative DFS to avoid call-stack overflow
    const Frame = struct {
        u: u32,
        iter: u32,
    };
    const stack = try alloc.alloc(Frame, n + 4);
    var sp: usize = 0;
    var timer: i32 = 0;
    var root_children: u32 = 0;
    var has_cut_vertex = false;

    tin[0] = timer;
    low[0] = timer;
    timer += 1;
    stack[sp] = .{ .u = 0, .iter = g.row_ptr[0] };
    sp += 1;

    while (sp > 0) {
        var top = &stack[sp - 1];
        const u = top.u;
        const end_e = g.row_ptr[u + 1];
        if (top.iter < end_e) {
            const pos = top.iter;
            top.iter += 1;
            const v = g.col_to[pos];
            const eid = g.col_eid[pos];
            if (@as(i32, @intCast(eid)) == parent_eid[u]) continue;

            if (tin[v] < 0) {
                if (u == 0) root_children += 1;
                parent[v] = @intCast(u);
                parent_eid[v] = @intCast(eid);
                is_tree_edge[eid] = true;
                tin[v] = timer;
                low[v] = timer;
                timer += 1;
                stack[sp] = .{ .u = v, .iter = g.row_ptr[v] };
                sp += 1;
            } else if (tin[v] < low[u]) {
                low[u] = tin[v];
            }
        } else {
            sp -= 1;
            const p = parent[u];
            if (p >= 0) {
                const pu: usize = @intCast(p);
                if (low[u] < low[pu]) {
                    low[pu] = low[u];
                }
                if (pu != 0 and low[u] >= tin[pu]) {
                    has_cut_vertex = true;
                }
            }
        }
    }

    if (timer != @as(i32, @intCast(n)) or root_children > 1 or has_cut_vertex) {
        return null;
    }

    // Build E_0 from the deepest back-edge returning to root 0
    var e0_desc: i32 = -1;
    var e0_eid: u32 = 0;
    var e0_best_tin: i32 = -1;
    for (0..m) |eid| {
        if (!is_tree_edge[eid]) {
            const e = g.edges[eid];
            const other: i32 = if (e.u == 0) @intCast(e.v) else if (e.v == 0) @intCast(e.u) else -1;
            if (other >= 0 and tin[@intCast(other)] > e0_best_tin) {
                e0_best_tin = tin[@intCast(other)];
                e0_desc = other;
                e0_eid = @intCast(eid);
            }
        }
    }
    if (e0_desc < 0) return null;

    const vert_visited = try alloc.alloc(bool, n);
    @memset(vert_visited, false);
    const edge_used = try alloc.alloc(bool, m);
    @memset(edge_used, false);
    const vert_ear_id = try alloc.alloc(i32, n);
    const edge_ear_id = try alloc.alloc(i32, m);
    @memset(vert_ear_id, -1);
    @memset(edge_ear_id, -1);

    const max_ears = m - n + 1;
    const ears = try alloc.alloc(Ear, max_ears);
    const ear_verts = try alloc.alloc(u32, n + 2 * max_ears + 16);
    const tmp_path = try alloc.alloc(u32, n + 4);
    const bfs_q = try alloc.alloc(u32, n + 4);
    const bfs_parent = try alloc.alloc(i32, n);
    const bfs_peid = try alloc.alloc(i32, n);
    const bfs_seen = try alloc.alloc(u32, n);
    @memset(bfs_seen, 0);
    var bfs_stamp: u32 = 1;

    var ear_cnt: usize = 0;
    var ev_off: u32 = 0;

    // Ear 0: cycle 0 -> ... -> e0_desc -> 0
    {
        var path_len: usize = 0;
        var cur: u32 = @intCast(e0_desc);
        vert_visited[0] = true;
        vert_ear_id[0] = 0;
        edge_used[e0_eid] = true;
        edge_ear_id[e0_eid] = 0;
        var edges_in_ear: u32 = 1;

        while (cur != 0) {
            vert_visited[cur] = true;
            vert_ear_id[cur] = 0;
            tmp_path[path_len] = cur;
            path_len += 1;
            const peid: usize = @intCast(parent_eid[cur]);
            edge_used[peid] = true;
            edge_ear_id[peid] = 0;
            edges_in_ear += 1;
            cur = @intCast(parent[cur]);
        }

        const v_off = ev_off;
        ear_verts[ev_off] = 0;
        ev_off += 1;
        var r = path_len;
        while (r > 0) {
            r -= 1;
            ear_verts[ev_off] = tmp_path[r];
            ev_off += 1;
        }
        ear_verts[ev_off] = 0;
        ev_off += 1;

        ears[0] = .{
            .id = 0,
            .start_v = 0,
            .end_v = 0,
            .is_cycle = true,
            .vert_offset = v_off,
            .vert_len = ev_off - v_off,
            .edge_count = edges_in_ear,
        };
        ear_cnt = 1;
    }

    // Sequentially extract open ears covering all remaining edges and vertices
    // Prioritize tree/unvisited-endpoint ears first, then remaining chord edges
    var made_progress = true;
    while (made_progress) {
        made_progress = false;
        // Pass 1: find an unused edge (u -> v) where u is visited and v is unvisited
        var found_u: u32 = 0;
        var found_v: u32 = 0;
        var found_eid: usize = 0;
        var has_branch = false;

        outer: for (0..n) |u| {
            if (!vert_visited[u]) continue;
            for (g.row_ptr[u]..g.row_ptr[u + 1]) |pos| {
                const eid = g.col_eid[pos];
                if (edge_used[eid]) continue;
                const v = g.col_to[pos];
                if (!vert_visited[v]) {
                    found_u = @intCast(u);
                    found_v = v;
                    found_eid = eid;
                    has_branch = true;
                    break :outer;
                }
            }
        }

        if (has_branch) {
            made_progress = true;
            const eid_int: i32 = @intCast(ear_cnt);
            // BFS from found_v avoiding found_u until reaching any visited w != found_u
            bfs_stamp += 1;
            var qh: usize = 0;
            var qt: usize = 0;
            bfs_seen[found_v] = bfs_stamp;
            bfs_parent[found_v] = @intCast(found_u);
            bfs_peid[found_v] = @intCast(found_eid);
            bfs_q[qt] = found_v;
            qt += 1;

            var hit_w: i32 = -1;
            var hit_eid: i32 = -1;
            var hit_prev: i32 = -1;

            bfs_loop: while (qh < qt) {
                const x = bfs_q[qh];
                qh += 1;
                for (g.row_ptr[x]..g.row_ptr[x + 1]) |pos| {
                    const y = g.col_to[pos];
                    const yeid = g.col_eid[pos];
                    if (y == found_u or edge_used[yeid]) continue;
                    if (vert_visited[y]) {
                        hit_w = @intCast(y);
                        hit_prev = @intCast(x);
                        hit_eid = @intCast(yeid);
                        break :bfs_loop;
                    }
                    if (bfs_seen[y] != bfs_stamp) {
                        bfs_seen[y] = bfs_stamp;
                        bfs_parent[y] = @intCast(x);
                        bfs_peid[y] = @intCast(yeid);
                        bfs_q[qt] = y;
                        qt += 1;
                    }
                }
            }
            if (hit_w < 0) return null;

            // Reconstruct internal path found_v -> ... -> hit_prev
            var path_len: usize = 0;
            var cur: i32 = hit_prev;
            var edges_in_ear: u32 = 1; // edge (hit_prev, hit_w)
            edge_used[@intCast(hit_eid)] = true;
            edge_ear_id[@intCast(hit_eid)] = eid_int;

            while (cur != @as(i32, @intCast(found_u))) {
                const cu: usize = @intCast(cur);
                vert_visited[cu] = true;
                vert_ear_id[cu] = eid_int;
                tmp_path[path_len] = @intCast(cu);
                path_len += 1;
                const peid: usize = @intCast(bfs_peid[cu]);
                edge_used[peid] = true;
                edge_ear_id[peid] = eid_int;
                edges_in_ear += 1;
                cur = bfs_parent[cu];
            }

            const v_off = ev_off;
            ear_verts[ev_off] = found_u;
            ev_off += 1;
            var r = path_len;
            while (r > 0) {
                r -= 1;
                ear_verts[ev_off] = tmp_path[r];
                ev_off += 1;
            }
            ear_verts[ev_off] = @intCast(hit_w);
            ev_off += 1;

            ears[ear_cnt] = .{
                .id = @intCast(ear_cnt),
                .start_v = found_u,
                .end_v = @intCast(hit_w),
                .is_cycle = false,
                .vert_offset = v_off,
                .vert_len = ev_off - v_off,
                .edge_count = edges_in_ear,
            };
            ear_cnt += 1;
            continue;
        }
    }

    // Pass 2: any remaining unused edges have both endpoints already visited -> 1-edge open ears
    for (0..m) |eid| {
        if (!edge_used[eid]) {
            const e = g.edges[eid];
            if (!vert_visited[e.u] or !vert_visited[e.v] or e.u == e.v) return null;
            const eid_int: i32 = @intCast(ear_cnt);
            edge_used[eid] = true;
            edge_ear_id[eid] = eid_int;

            const v_off = ev_off;
            ear_verts[ev_off] = e.u;
            ear_verts[ev_off + 1] = e.v;
            ev_off += 2;

            ears[ear_cnt] = .{
                .id = @intCast(ear_cnt),
                .start_v = e.u,
                .end_v = e.v,
                .is_cycle = false,
                .vert_offset = v_off,
                .vert_len = 2,
                .edge_count = 1,
            };
            ear_cnt += 1;
        }
    }

    const b_idx = ear_cnt;

    // Vectorized SIMD128 check: every vertex and every edge must be covered (ear_id >= 0)
    if (!allNonNegativeSimd(vert_ear_id) or !allNonNegativeSimd(edge_ear_id)) {
        return null;
    }

    // Build bipolar st-numbering via ear insertion on a doubly-linked list!
    // Base ear E_0: s = ear_verts[0], t = ear_verts[1] (s and t are consecutive at ends)
    const next_node = try alloc.alloc(i32, n);
    const prev_node = try alloc.alloc(i32, n);
    const in_order = try alloc.alloc(bool, n);
    @memset(next_node, -1);
    @memset(prev_node, -1);
    @memset(in_order, false);

    const e0 = ears[0];
    const s_node = ear_verts[e0.vert_offset];
    const t_node = ear_verts[e0.vert_offset + 1];
    // Order E_0 vertices as s_node -> v_{len-2} -> ... -> t_node
    var tail: usize = s_node;
    in_order[s_node] = true;
    var idx = e0.vert_len - 1;
    while (idx >= 1) : (idx -= 1) {
        const v = ear_verts[e0.vert_offset + idx];
        if (!in_order[v]) {
            next_node[tail] = @intCast(v);
            prev_node[v] = @intCast(tail);
            in_order[v] = true;
            tail = v;
        }
    }

    // Track position index lazily or maintain linked-list order for each open ear k >= 1
    // Since n <= 512, scanning from s_node gives exact relative order of start_v vs end_v
    const pos_rank = try alloc.alloc(u32, n);
    for (1..b_idx) |k| {
        const ear = ears[k];
        if (ear.vert_len <= 2) continue; // chord edge between two already-placed vertices

        // Refresh ranks along current chain
        var rk: u32 = 0;
        var p_cur: i32 = @intCast(s_node);
        while (p_cur != -1) {
            const pu: usize = @intCast(p_cur);
            pos_rank[pu] = rk;
            rk += 1;
            p_cur = next_node[pu];
        }

        const u_a = ear.start_v;
        const u_b = ear.end_v;
        const forward = pos_rank[u_a] < pos_rank[u_b];
        const anchor_left = if (forward) u_a else u_b;
        const anchor_right = next_node[anchor_left];

        // Insert internal vertices right after anchor_left in direction anchor_left -> anchor_right
        var insert_after: usize = anchor_left;
        if (forward) {
            for (1..ear.vert_len - 1) |j| {
                const v = ear_verts[ear.vert_offset + j];
                next_node[insert_after] = @intCast(v);
                prev_node[v] = @intCast(insert_after);
                in_order[v] = true;
                insert_after = v;
            }
        } else {
            var j = ear.vert_len - 1;
            while (j > 1) {
                j -= 1;
                const v = ear_verts[ear.vert_offset + j];
                next_node[insert_after] = @intCast(v);
                prev_node[v] = @intCast(insert_after);
                in_order[v] = true;
                insert_after = v;
            }
        }
        next_node[insert_after] = anchor_right;
        if (anchor_right >= 0) {
            prev_node[@intCast(anchor_right)] = @intCast(insert_after);
        }
    }

    const st_num = try alloc.alloc(u32, n);
    var num: u32 = 0;
    var scan: i32 = @intCast(s_node);
    while (scan != -1) {
        const su: usize = @intCast(scan);
        st_num[su] = num;
        num += 1;
        scan = next_node[su];
    }
    if (num != n) return null;

    // Verify bipolar st-numbering property: every v != s, t has a lower and higher neighbor!
    for (0..n) |v| {
        if (v == s_node or v == t_node) continue;
        var has_lo = false;
        var has_hi = false;
        for (g.row_ptr[v]..g.row_ptr[v + 1]) |p| {
            const nb = g.col_to[p];
            if (st_num[nb] < st_num[v]) has_lo = true;
            if (st_num[nb] > st_num[v]) has_hi = true;
        }
        if (!has_lo or !has_hi) return null;
    }

    return EarDecomposition{
        .ears = ears[0..b_idx],
        .ear_verts = ear_verts[0..ev_off],
        .edge_ear_id = edge_ear_id,
        .vert_ear_id = vert_ear_id,
        .st_num = st_num,
        .s_node = s_node,
        .t_node = t_node,
    };
}

inline fn allNonNegativeSimd(arr: []const i32) bool {
    const zero: @Vector(4, i32) = @splat(0);
    var i: usize = 0;
    while (i + 4 <= arr.len) : (i += 4) {
        const v: @Vector(4, i32) = arr[i..][0..4].*;
        if (@reduce(.Or, v < zero)) return false;
    }
    while (i < arr.len) : (i += 1) {
        if (arr[i] < 0) return false;
    }
    return true;
}
