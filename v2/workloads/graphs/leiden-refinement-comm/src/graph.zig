const std = @import("std");

pub const WeightedGraph = struct {
    n: usize,
    offsets: []u32,
    neighbors: []u32,
    weights: []f64,
    /// Total incident weight per vertex (including 2 * self-loop weight)
    strength: []f64,
    /// Self-loop weight (stored once per vertex, contributes 2 * self_loop to 2m)
    self_loops: []f64,
    /// Total edge weight sum (sum_u strength[u] = 2 * m)
    two_m: f64,

    pub fn fromUndirectedEdges(
        n: usize,
        u_list: []const u32,
        v_list: []const u32,
        w_list: []const f64,
        alloc: std.mem.Allocator,
    ) WeightedGraph {
        var deg = alloc.alloc(u32, n) catch unreachable;
        @memset(deg, 0);

        var self_loops = alloc.alloc(f64, n) catch unreachable;
        @memset(self_loops, 0.0);

        var strength = alloc.alloc(f64, n) catch unreachable;
        @memset(strength, 0.0);

        for (u_list, v_list, w_list) |u, v, w| {
            if (u == v) {
                self_loops[u] += w;
                strength[u] += 2.0 * w;
            } else {
                deg[u] += 1;
                deg[v] += 1;
                strength[u] += w;
                strength[v] += w;
            }
        }

        var offsets = alloc.alloc(u32, n + 1) catch unreachable;
        var sum: u32 = 0;
        for (0..n) |i| {
            offsets[i] = sum;
            sum += deg[i];
        }
        offsets[n] = sum;

        var neighbors = alloc.alloc(u32, sum) catch unreachable;
        var weights = alloc.alloc(f64, sum) catch unreachable;
        var cur = alloc.alloc(u32, n) catch unreachable;
        @memcpy(cur, offsets[0..n]);

        for (u_list, v_list, w_list) |u, v, w| {
            if (u == v) continue;
            const pu = cur[u];
            neighbors[pu] = v;
            weights[pu] = w;
            cur[u] = pu + 1;

            const pv = cur[v];
            neighbors[pv] = u;
            weights[pv] = w;
            cur[v] = pv + 1;
        }

        var two_m: f64 = 0.0;
        for (strength) |s| two_m += s;

        return .{
            .n = n,
            .offsets = offsets,
            .neighbors = neighbors,
            .weights = weights,
            .strength = strength,
            .self_loops = self_loops,
            .two_m = two_m,
        };
    }

    /// Aggregate graph according to supernode mapping `super_of[0..n]` into `num_super` vertices.
    pub fn aggregate(
        self: *const WeightedGraph,
        super_of: []const u32,
        num_super: usize,
        alloc: std.mem.Allocator,
    ) WeightedGraph {
        // Group original vertices by supernode
        var cnt = alloc.alloc(u32, num_super) catch unreachable;
        @memset(cnt, 0);
        for (0..self.n) |u| cnt[super_of[u]] += 1;

        var grp_off = alloc.alloc(u32, num_super + 1) catch unreachable;
        var ssum: u32 = 0;
        for (0..num_super) |s| {
            grp_off[s] = ssum;
            ssum += cnt[s];
        }
        grp_off[num_super] = ssum;

        var grp_nodes = alloc.alloc(u32, self.n) catch unreachable;
        var grp_cur = alloc.alloc(u32, num_super) catch unreachable;
        @memcpy(grp_cur, grp_off[0..num_super]);
        for (0..self.n) |u| {
            const s = super_of[u];
            grp_nodes[grp_cur[s]] = @intCast(u);
            grp_cur[s] += 1;
        }

        var self_loops = alloc.alloc(f64, num_super) catch unreachable;
        @memset(self_loops, 0.0);
        var strength = alloc.alloc(f64, num_super) catch unreachable;
        @memset(strength, 0.0);

        // Two-pass CSR construction using stamped accumulator arrays
        var stamp = alloc.alloc(u32, num_super) catch unreachable;
        @memset(stamp, std.math.maxInt(u32));
        var acc_w = alloc.alloc(f64, num_super) catch unreachable;
        var touched = alloc.alloc(u32, num_super) catch unreachable;

        var out_deg = alloc.alloc(u32, num_super) catch unreachable;
        @memset(out_deg, 0);

        var total_directed: u32 = 0;
        for (0..num_super) |su| {
            var n_touched: usize = 0;
            const g_start = grp_off[su];
            const g_end = grp_off[su + 1];
            for (g_start..g_end) |gi| {
                const u = grp_nodes[gi];
                self_loops[su] += self.self_loops[u];
                strength[su] += self.strength[u];

                const e_start = self.offsets[u];
                const e_end = self.offsets[u + 1];
                for (e_start..e_end) |ei| {
                    const v = self.neighbors[ei];
                    const w = self.weights[ei];
                    const sv = super_of[v];
                    if (sv == su) {
                        // Each undirected intra-supernode edge appears twice in adjacency lists
                        self_loops[su] += 0.5 * w;
                    } else {
                        if (stamp[sv] != @as(u32, @intCast(su))) {
                            stamp[sv] = @intCast(su);
                            acc_w[sv] = 0.0;
                            touched[n_touched] = sv;
                            n_touched += 1;
                        }
                        acc_w[sv] += w;
                    }
                }
            }
            out_deg[su] = @intCast(n_touched);
            total_directed += @intCast(n_touched);
        }

        var offsets = alloc.alloc(u32, num_super + 1) catch unreachable;
        var off_sum: u32 = 0;
        for (0..num_super) |su| {
            offsets[su] = off_sum;
            off_sum += out_deg[su];
        }
        offsets[num_super] = off_sum;

        var neighbors = alloc.alloc(u32, total_directed) catch unreachable;
        var weights = alloc.alloc(f64, total_directed) catch unreachable;

        @memset(stamp, std.math.maxInt(u32));
        for (0..num_super) |su| {
            var n_touched: usize = 0;
            const g_start = grp_off[su];
            const g_end = grp_off[su + 1];
            for (g_start..g_end) |gi| {
                const u = grp_nodes[gi];
                const e_start = self.offsets[u];
                const e_end = self.offsets[u + 1];
                for (e_start..e_end) |ei| {
                    const v = self.neighbors[ei];
                    const sv = super_of[v];
                    if (sv == su) continue;
                    if (stamp[sv] != @as(u32, @intCast(su))) {
                        stamp[sv] = @intCast(su);
                        acc_w[sv] = 0.0;
                        touched[n_touched] = sv;
                        n_touched += 1;
                    }
                    acc_w[sv] += self.weights[ei];
                }
            }
            const base = offsets[su];
            for (0..n_touched) |k| {
                const sv = touched[k];
                neighbors[base + k] = sv;
                weights[base + k] = acc_w[sv];
            }
        }

        return .{
            .n = num_super,
            .offsets = offsets,
            .neighbors = neighbors,
            .weights = weights,
            .strength = strength,
            .self_loops = self_loops,
            .two_m = self.two_m,
        };
    }
};
