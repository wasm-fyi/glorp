const std = @import("std");
const vec = @import("vectors.zig");
const knn = @import("knn_graph.zig");

pub const BuildParams = struct {
    r_max: usize = 24, // Maximum out-degree R
    l_build: usize = 40, // Beam width L during trajectory search
    c_max: usize = 80, // Maximum candidate pool size C fed to MRNG pruning
};

const BeamEntry = struct {
    id: u32,
    dist: f32,
    expanded: bool,
};

pub const SearchStats = struct {
    hops: u32,
    dist_evals: u32,
};

pub const BuildStats = struct {
    nav_node: u32,
    total_edges: u32,
    max_out_degree: u32,
    min_out_degree: u32,
    tree_repairs: u32,
    reachable_nodes: u32,
};

pub const NsgIndex = struct {
    n: usize,
    r_max: usize,
    nav_node: u32,
    // Fixed-stride adjacency table [n * r_max] + per-node degree [n]
    adj: []u32,
    deg: []u16,
    // Reusable generation-stamped visited array for O(1) query reset
    visited: []u32,
    visit_gen: u32,

    pub inline fn neighborsOf(self: *const NsgIndex, u: usize) []const u32 {
        return self.adj[u * self.r_max ..][0..self.deg[u]];
    }

    inline fn nextGen(self: *NsgIndex) u32 {
        self.visit_gen +%= 1;
        if (self.visit_gen == 0) {
            @memset(self.visited, 0);
            self.visit_gen = 1;
        }
        return self.visit_gen;
    }

    /// Insert a candidate into a sorted bounded beam pool (capacity L).
    /// Returns the index where it was inserted (or beam.len if rejected).
    fn insertBeam(beam: []BeamEntry, len: *usize, cap: usize, id: u32, dist: f32) usize {
        const cur = len.*;
        if (cur == cap and (dist > beam[cap - 1].dist or (dist == beam[cap - 1].dist and id >= beam[cap - 1].id))) {
            return cap;
        }
        var lo: usize = 0;
        var hi: usize = cur;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (beam[mid].dist < dist or (beam[mid].dist == dist and beam[mid].id < id)) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if (lo >= cap) return cap;

        const new_len = @min(cur + 1, cap);
        var j = new_len - 1;
        while (j > lo) : (j -= 1) {
            beam[j] = beam[j - 1];
        }
        beam[lo] = .{ .id = id, .dist = dist, .expanded = false };
        len.* = new_len;
        return lo;
    }

    /// Search on the initial kNN graph to locate the dataset point nearest to the global centroid
    /// (the NSG Navigating Node n*).
    fn findNavigatingNode(
        allocator: std.mem.Allocator,
        ds: *const vec.Dataset,
        seed_knn: *const knn.KnnGraph,
        visited: []u32,
        gen: u32,
    ) !u32 {
        const beam_cap: usize = 64;
        const beam = try allocator.alloc(BeamEntry, beam_cap);
        defer allocator.free(beam);

        var len: usize = 0;
        const start_id: u32 = 0;
        visited[start_id] = gen;
        _ = insertBeam(beam, &len, beam_cap, start_id, vec.l2DistSq(&ds.centroid, ds.baseVec(start_id)));

        var k_idx: usize = 0;
        while (k_idx < len) {
            if (beam[k_idx].expanded) {
                k_idx += 1;
                continue;
            }
            beam[k_idx].expanded = true;
            const u = beam[k_idx].id;
            var next_k = k_idx + 1;

            for (seed_knn.rowNeighbors(u)) |nb| {
                if (visited[nb] == gen) continue;
                visited[nb] = gen;
                const d = vec.l2DistSq(&ds.centroid, ds.baseVec(nb));
                const ins = insertBeam(beam, &len, beam_cap, nb, d);
                if (ins < next_k) next_k = ins;
            }
            k_idx = next_k;
        }

        return beam[0].id;
    }

    /// Trajectory beam search on seed kNN graph starting from nav_node toward target `q_id`.
    /// Records all expanded candidates along the search path into `fullset` for MRNG pruning.
    fn searchTrajectory(
        ds: *const vec.Dataset,
        seed_knn: *const knn.KnnGraph,
        nav_node: u32,
        q_id: usize,
        l_build: usize,
        visited: []u32,
        gen: u32,
        beam: []BeamEntry,
        fullset: []vec.Neighbor,
    ) usize {
        const q_vec = ds.baseVec(q_id);
        var beam_len: usize = 0;
        var full_len: usize = 0;

        visited[nav_node] = gen;
        const d_nav = vec.l2DistSq(q_vec, ds.baseVec(nav_node));
        _ = insertBeam(beam, &beam_len, l_build, nav_node, d_nav);

        // Seed initial kNN neighbors of nav_node into the beam
        for (seed_knn.rowNeighbors(nav_node)) |nb| {
            if (visited[nb] == gen) continue;
            visited[nb] = gen;
            const d = vec.l2DistSq(q_vec, ds.baseVec(nb));
            _ = insertBeam(beam, &beam_len, l_build, nb, d);
            if (beam_len >= l_build) break;
        }

        var k_idx: usize = 0;
        while (k_idx < beam_len) {
            if (beam[k_idx].expanded) {
                k_idx += 1;
                continue;
            }
            beam[k_idx].expanded = true;
            const u = beam[k_idx].id;
            if (u != q_id and full_len < fullset.len) {
                fullset[full_len] = .{ .id = u, .dist = beam[k_idx].dist };
                full_len += 1;
            }

            var next_k = k_idx + 1;
            for (seed_knn.rowNeighbors(u)) |nb| {
                if (visited[nb] == gen) continue;
                visited[nb] = gen;
                const d = vec.l2DistSq(q_vec, ds.baseVec(nb));
                const ins = insertBeam(beam, &beam_len, l_build, nb, d);
                if (ins < next_k) next_k = ins;
            }
            k_idx = next_k;
        }

        // Also include remaining unexpanded beam nodes and direct seed kNN neighbors
        for (0..beam_len) |i| {
            if (!beam[i].expanded and beam[i].id != q_id and full_len < fullset.len) {
                fullset[full_len] = .{ .id = beam[i].id, .dist = beam[i].dist };
                full_len += 1;
            }
        }
        for (seed_knn.rowNeighbors(q_id)) |nb| {
            if (visited[nb] == gen or nb == q_id) continue;
            visited[nb] = gen;
            if (full_len < fullset.len) {
                fullset[full_len] = .{ .id = nb, .dist = vec.l2DistSq(q_vec, ds.baseVec(nb)) };
                full_len += 1;
            }
        }

        return full_len;
    }

    /// MRNG Occlusion Edge Selection (Fu et al., VLDB 2019 Algorithm 2: sync_prune).
    /// Sorts candidate pool ascending by distance to node `p`, then greedily accepts
    /// candidate `v` iff no already-accepted neighbor `u` occludes `v` (i.e., dist(u, v) < dist(p, v)).
    fn mrngSelect(
        ds: *const vec.Dataset,
        p_id: usize,
        pool: []vec.Neighbor,
        r_max: usize,
        c_max: usize,
        out_adj: []u32,
    ) u16 {
        if (pool.len == 0) return 0;

        std.sort.pdq(vec.Neighbor, pool, {}, vec.Neighbor.lessThan);
        const limit = @min(pool.len, c_max);

        var selected: usize = 0;
        var i: usize = 0;
        while (i < limit and selected < r_max) : (i += 1) {
            const cand = pool[i];
            if (cand.id == p_id) continue;

            // Check duplicate
            var dup = false;
            for (0..selected) |j| {
                if (out_adj[j] == cand.id) {
                    dup = true;
                    break;
                }
            }
            if (dup) continue;

            // MRNG lune occlusion test: reject cand if exists selected u with dist(u, cand) < dist(p, cand)
            var occluded = false;
            const vc = ds.baseVec(cand.id);
            for (0..selected) |j| {
                const u = out_adj[j];
                const d_uc = vec.l2DistSq(ds.baseVec(u), vc);
                if (d_uc < cand.dist) {
                    occluded = true;
                    break;
                }
            }

            if (!occluded) {
                out_adj[selected] = cand.id;
                selected += 1;
            }
        }

        // Guarantee at least 1 nearest outgoing neighbor if pool non-empty
        if (selected == 0 and limit > 0) {
            for (0..limit) |k| {
                if (pool[k].id != p_id) {
                    out_adj[0] = pool[k].id;
                    selected = 1;
                    break;
                }
            }
        }

        return @intCast(selected);
    }

    /// Interlink reverse edges (v -> p) for every forward edge (p -> v), re-applying
    /// MRNG occlusion pruning whenever a target node's out-degree would exceed R.
    fn interInsert(self: *NsgIndex, ds: *const vec.Dataset) void {
        var scratch: [64]vec.Neighbor = undefined;
        const r_max = self.r_max;

        for (0..self.n) |p| {
            const p_u32: u32 = @intCast(p);
            const p_deg = self.deg[p];
            for (0..p_deg) |ei| {
                const v: usize = self.adj[p * r_max + ei];
                const v_deg = self.deg[v];
                const v_row = self.adj[v * r_max ..][0..r_max];

                // Skip if p is already an out-neighbor of v
                var exists = false;
                for (0..v_deg) |j| {
                    if (v_row[j] == p_u32) {
                        exists = true;
                        break;
                    }
                }
                if (exists) continue;

                if (v_deg < r_max) {
                    v_row[v_deg] = p_u32;
                    self.deg[v] = v_deg + 1;
                } else {
                    // Degree saturated: merge existing R neighbors + p and re-run MRNG occlusion prune
                    const vv = ds.baseVec(v);
                    var cnt: usize = 0;
                    for (0..v_deg) |j| {
                        const nb = v_row[j];
                        scratch[cnt] = .{ .id = nb, .dist = vec.l2DistSq(vv, ds.baseVec(nb)) };
                        cnt += 1;
                    }
                    scratch[cnt] = .{ .id = p_u32, .dist = vec.l2DistSq(vv, ds.baseVec(p)) };
                    cnt += 1;

                    self.deg[v] = mrngSelect(ds, v, scratch[0..cnt], r_max, cnt, v_row);
                }
            }
        }
    }

    /// Iterative DFS from nav_node marking reachable nodes in `reached`.
    fn runDfs(self: *const NsgIndex, start: u32, reached: []bool, stack: []u32) u32 {
        var top: usize = 0;
        var newly_reached: u32 = 0;

        if (!reached[start]) {
            reached[start] = true;
            newly_reached += 1;
        }
        stack[top] = start;
        top += 1;

        while (top > 0) {
            top -= 1;
            const u = stack[top];
            for (self.neighborsOf(u)) |nb| {
                if (!reached[nb]) {
                    reached[nb] = true;
                    newly_reached += 1;
                    stack[top] = nb;
                    top += 1;
                }
            }
        }
        return newly_reached;
    }

    /// Enforce full graph reachability from nav_node via DFS tree growth (NSG tree_grow).
    fn treeGrow(self: *NsgIndex, allocator: std.mem.Allocator, ds: *const vec.Dataset) !struct { repairs: u32, reachable: u32 } {
        const reached = try allocator.alloc(bool, self.n);
        defer allocator.free(reached);
        @memset(reached, false);

        const stack = try allocator.alloc(u32, self.n);
        defer allocator.free(stack);

        const beam_out = try allocator.alloc(vec.Neighbor, 16);
        defer allocator.free(beam_out);

        var reachable = self.runDfs(self.nav_node, reached, stack);
        var repairs: u32 = 0;

        var scan: usize = 0;
        while (reachable < self.n) {
            // Find next unvisited node w
            while (scan < self.n and reached[scan]) : (scan += 1) {}
            if (scan >= self.n) break;
            const w: u32 = @intCast(scan);

            // Search from nav_node toward w to find the nearest already-reached anchor u
            _ = self.search(ds, ds.baseVec(w), 32, beam_out);
            var anchor: u32 = self.nav_node;
            for (beam_out) |cand| {
                if (reached[cand.id]) {
                    anchor = cand.id;
                    break;
                }
            }

            // Attach directed edge anchor -> w (replacing farthest edge if saturated)
            const a_row = self.adj[anchor * self.r_max ..][0..self.r_max];
            const a_deg = self.deg[anchor];
            if (a_deg < self.r_max) {
                a_row[a_deg] = w;
                self.deg[anchor] = a_deg + 1;
            } else {
                // Replace farthest neighbor to preserve bounded out-degree R
                const va = ds.baseVec(anchor);
                var worst_idx: usize = 0;
                var worst_d: f32 = -1.0;
                for (0..a_deg) |j| {
                    const dj = vec.l2DistSq(va, ds.baseVec(a_row[j]));
                    if (dj > worst_d) {
                        worst_d = dj;
                        worst_idx = j;
                    }
                }
                a_row[worst_idx] = w;
            }
            repairs += 1;
            reachable += self.runDfs(w, reached, stack);
        }

        return .{ .repairs = repairs, .reachable = reachable };
    }

    /// Construct the full NSG index from a dataset and seed kNN graph.
    pub fn build(
        allocator: std.mem.Allocator,
        ds: *const vec.Dataset,
        seed_knn: *const knn.KnnGraph,
        params: BuildParams,
    ) !struct { index: NsgIndex, stats: BuildStats } {
        const n = ds.n;
        const r_max = params.r_max;

        const adj = try allocator.alloc(u32, n * r_max);
        const deg = try allocator.alloc(u16, n);
        const visited = try allocator.alloc(u32, n);
        @memset(deg, 0);
        @memset(visited, 0);

        var idx = NsgIndex{
            .n = n,
            .r_max = r_max,
            .nav_node = 0,
            .adj = adj,
            .deg = deg,
            .visited = visited,
            .visit_gen = 0,
        };

        // Step 1: Locate navigating node closest to dataset centroid
        idx.nav_node = try findNavigatingNode(allocator, ds, seed_knn, idx.visited, idx.nextGen());

        // Step 2 & 3: Trajectory search + MRNG occlusion pruning for every node
        const beam = try allocator.alloc(BeamEntry, params.l_build);
        defer allocator.free(beam);
        const fullset = try allocator.alloc(vec.Neighbor, params.l_build * 3 + seed_knn.k);
        defer allocator.free(fullset);

        for (0..n) |p| {
            const gen = idx.nextGen();
            const f_len = searchTrajectory(
                ds,
                seed_knn,
                idx.nav_node,
                p,
                params.l_build,
                idx.visited,
                gen,
                beam,
                fullset,
            );
            const row = idx.adj[p * r_max ..][0..r_max];
            idx.deg[p] = mrngSelect(ds, p, fullset[0..f_len], r_max, params.c_max, row);
        }

        // Step 4: Reverse edge interlinking with bounded-degree MRNG re-pruning
        idx.interInsert(ds);

        // Step 5: DFS connectivity repair guaranteeing 100% reachability from nav_node
        const tree_info = try idx.treeGrow(allocator, ds);

        // Collect graph degree statistics
        var total_edges: u32 = 0;
        var max_deg: u32 = 0;
        var min_deg: u32 = @intCast(r_max);
        for (0..n) |p| {
            const d: u32 = idx.deg[p];
            total_edges += d;
            if (d > max_deg) max_deg = d;
            if (d < min_deg) min_deg = d;
        }

        return .{
            .index = idx,
            .stats = .{
                .nav_node = idx.nav_node,
                .total_edges = total_edges,
                .max_out_degree = max_deg,
                .min_out_degree = min_deg,
                .tree_repairs = tree_info.repairs,
                .reachable_nodes = tree_info.reachable,
            },
        };
    }

    /// Greedy best-first beam search on the NSG starting from nav_node.
    pub fn search(
        self: *NsgIndex,
        ds: *const vec.Dataset,
        query: *const [vec.DIM]f32,
        l_search: usize,
        out_topk: []vec.Neighbor,
    ) SearchStats {
        var beam_buf: [128]BeamEntry = undefined;
        const cap = @min(l_search, beam_buf.len);
        const beam = beam_buf[0..cap];

        const gen = self.nextGen();
        var len: usize = 0;
        var hops: u32 = 0;
        var dist_evals: u32 = 0;

        self.visited[self.nav_node] = gen;
        const d0 = vec.l2DistSq(query, ds.baseVec(self.nav_node));
        dist_evals += 1;
        _ = insertBeam(beam, &len, cap, self.nav_node, d0);

        var k_idx: usize = 0;
        while (k_idx < len) {
            if (beam[k_idx].expanded) {
                k_idx += 1;
                continue;
            }
            beam[k_idx].expanded = true;
            hops += 1;
            const u = beam[k_idx].id;
            var next_k = k_idx + 1;

            for (self.neighborsOf(u)) |nb| {
                if (self.visited[nb] == gen) continue;
                self.visited[nb] = gen;
                const d = vec.l2DistSq(query, ds.baseVec(nb));
                dist_evals += 1;
                const ins = insertBeam(beam, &len, cap, nb, d);
                if (ins < next_k) next_k = ins;
            }
            k_idx = next_k;
        }

        const out_n = @min(out_topk.len, len);
        for (0..out_n) |i| {
            out_topk[i] = .{ .id = beam[i].id, .dist = beam[i].dist };
        }
        return .{ .hops = hops, .dist_evals = dist_evals };
    }
};
