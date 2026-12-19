const std = @import("std");

pub const NULL_NODE: u32 = std.math.maxInt(u32);

pub const Node = struct {
    time: f64,
    pop: u8,
    is_sample: bool,
};

pub const Edge = struct {
    left: f64,
    right: f64,
    parent: u32,
    child: u32,
};

pub const Site = struct {
    position: f64,
    ancestral_state: u8,
};

pub const Mutation = struct {
    site: u32,
    node: u32,
    derived_state: u8,
};

pub const SummaryStats = struct {
    pi: f64,
    theta_w: f64,
    tajima_d: f64,
    hudson_fst: f64,
    seg_sites: u32,
    num_trees: u32,
    total_branch_length_sum: f64,
};

pub const TreeSequence = struct {
    sequence_length: f64,
    nodes: []const Node,
    edges: []const Edge,
    sites: []const Site,
    mutations: []const Mutation,

    pub fn analyze(self: *const TreeSequence, alloc: std.mem.Allocator) !SummaryStats {
        const n_nodes = self.nodes.len;
        const n_edges = self.edges.len;

        // Build edge-in and edge-out index tables matching tskit ordering
        const edge_in = try alloc.alloc(u32, n_edges);
        const edge_out = try alloc.alloc(u32, n_edges);
        for (0..n_edges) |i| {
            edge_in[i] = @intCast(i);
            edge_out[i] = @intCast(i);
        }

        const Ctx = struct {
            nodes: []const Node,
            edges: []const Edge,
        };
        const ctx = Ctx{ .nodes = self.nodes, .edges = self.edges };

        std.sort.pdq(u32, edge_in, ctx, struct {
            fn lessThan(c: Ctx, a_idx: u32, b_idx: u32) bool {
                const a = c.edges[a_idx];
                const b = c.edges[b_idx];
                if (a.left != b.left) return a.left < b.left;
                const ta = c.nodes[a.parent].time;
                const tb = c.nodes[b.parent].time;
                if (ta != tb) return ta < tb;
                if (a.parent != b.parent) return a.parent < b.parent;
                return a.child < b.child;
            }
        }.lessThan);

        std.sort.pdq(u32, edge_out, ctx, struct {
            fn lessThan(c: Ctx, a_idx: u32, b_idx: u32) bool {
                const a = c.edges[a_idx];
                const b = c.edges[b_idx];
                if (a.right != b.right) return a.right < b.right;
                const ta = c.nodes[a.parent].time;
                const tb = c.nodes[b.parent].time;
                if (ta != tb) return ta > tb;
                if (a.parent != b.parent) return a.parent < b.parent;
                return a.child < b.child;
            }
        }.lessThan);

        // Incremental marginal tree state
        const parent = try alloc.alloc(u32, n_nodes);
        const samples_p0 = try alloc.alloc(u32, n_nodes);
        const samples_p1 = try alloc.alloc(u32, n_nodes);
        @memset(parent, NULL_NODE);
        @memset(samples_p0, 0);
        @memset(samples_p1, 0);

        var n0: u32 = 0;
        var n1: u32 = 0;
        for (self.nodes, 0..) |nd, u| {
            if (nd.is_sample) {
                if (nd.pop == 0) {
                    samples_p0[u] = 1;
                    n0 += 1;
                } else {
                    samples_p1[u] = 1;
                    n1 += 1;
                }
            }
        }
        const n_total: u32 = n0 + n1;

        // Track site mutations: sites and mutations are sorted by position / site index
        var in_ptr: usize = 0;
        var out_ptr: usize = 0;
        var site_ptr: usize = 0;
        var mut_ptr: usize = 0;
        var t_left: f64 = 0.0;

        var pi_sum: f64 = 0.0;
        var pi0_sum: f64 = 0.0;
        var pi1_sum: f64 = 0.0;
        var pi01_sum: f64 = 0.0;
        var seg_sites: u32 = 0;
        var num_trees: u32 = 0;
        var total_branch_length_sum: f64 = 0.0;

        while (t_left < self.sequence_length) {
            // Remove edges whose right == t_left
            while (out_ptr < n_edges and self.edges[edge_out[out_ptr]].right == t_left) {
                const e = self.edges[edge_out[out_ptr]];
                out_ptr += 1;
                const d0 = samples_p0[e.child];
                const d1 = samples_p1[e.child];
                parent[e.child] = NULL_NODE;
                var u = e.parent;
                while (u != NULL_NODE) {
                    samples_p0[u] -= d0;
                    samples_p1[u] -= d1;
                    u = parent[u];
                }
            }

            // Insert edges whose left == t_left
            while (in_ptr < n_edges and self.edges[edge_in[in_ptr]].left == t_left) {
                const e = self.edges[edge_in[in_ptr]];
                in_ptr += 1;
                const d0 = samples_p0[e.child];
                const d1 = samples_p1[e.child];
                parent[e.child] = e.parent;
                var u = e.parent;
                while (u != NULL_NODE) {
                    samples_p0[u] += d0;
                    samples_p1[u] += d1;
                    u = parent[u];
                }
            }

            var t_right = self.sequence_length;
            if (in_ptr < n_edges and self.edges[edge_in[in_ptr]].left < t_right) {
                t_right = self.edges[edge_in[in_ptr]].left;
            }
            if (out_ptr < n_edges and self.edges[edge_out[out_ptr]].right < t_right) {
                t_right = self.edges[edge_out[out_ptr]].right;
            }

            // Compute total branch length of current marginal tree
            var tbl: f64 = 0.0;
            for (0..n_nodes) |u| {
                const p = parent[u];
                if (p != NULL_NODE and (samples_p0[u] + samples_p1[u]) > 0) {
                    tbl += self.nodes[p].time - self.nodes[u].time;
                }
            }
            total_branch_length_sum += tbl;
            num_trees += 1;

            // Process sites within [t_left, t_right)
            while (site_ptr < self.sites.len and self.sites[site_ptr].position < t_right) {
                const s_idx: u32 = @intCast(site_ptr);
                site_ptr += 1;

                var c0: u32 = 0;
                var c1: u32 = 0;
                while (mut_ptr < self.mutations.len and self.mutations[mut_ptr].site == s_idx) {
                    const m = self.mutations[mut_ptr];
                    mut_ptr += 1;
                    if (m.derived_state != self.sites[s_idx].ancestral_state) {
                        c0 += samples_p0[m.node];
                        c1 += samples_p1[m.node];
                    }
                }
                if (c0 > n0) c0 = n0;
                if (c1 > n1) c1 = n1;
                const c_tot = c0 + c1;
                if (c_tot > 0 and c_tot < n_total) {
                    seg_sites += 1;
                    const cf: f64 = @floatFromInt(c_tot);
                    const nf: f64 = @floatFromInt(n_total);
                    pi_sum += (2.0 * cf * (nf - cf)) / (nf * (nf - 1.0));
                }
                if (n0 > 1) {
                    const c0f: f64 = @floatFromInt(c0);
                    const n0f: f64 = @floatFromInt(n0);
                    pi0_sum += (2.0 * c0f * (n0f - c0f)) / (n0f * (n0f - 1.0));
                }
                if (n1 > 1) {
                    const c1f: f64 = @floatFromInt(c1);
                    const n1f: f64 = @floatFromInt(n1);
                    pi1_sum += (2.0 * c1f * (n1f - c1f)) / (n1f * (n1f - 1.0));
                }
                if (n0 > 0 and n1 > 0) {
                    const c0f: f64 = @floatFromInt(c0);
                    const c1f: f64 = @floatFromInt(c1);
                    const n0f: f64 = @floatFromInt(n0);
                    const n1f: f64 = @floatFromInt(n1);
                    pi01_sum += (c0f * (n1f - c1f) + (n0f - c0f) * c1f) / (n0f * n1f);
                }
            }

            t_left = t_right;
        }

        // Exact Tajima's D constants for sample count n_total
        var a1: f64 = 0.0;
        var a2: f64 = 0.0;
        for (1..n_total) |i| {
            const inv: f64 = 1.0 / @as(f64, @floatFromInt(i));
            a1 += inv;
            a2 += inv * inv;
        }
        const nf: f64 = @floatFromInt(n_total);
        const b1 = (nf + 1.0) / (3.0 * (nf - 1.0));
        const b2 = (2.0 * (nf * nf + nf + 3.0)) / (9.0 * nf * (nf - 1.0));
        const c1 = b1 - (1.0 / a1);
        const c2 = b2 - ((nf + 2.0) / (a1 * nf)) + (a2 / (a1 * a1));
        const e1 = c1 / a1;
        const e2 = c2 / (a1 * a1 + a2);

        const s_f: f64 = @floatFromInt(seg_sites);
        const theta_w = if (a1 > 0.0) s_f / a1 else 0.0;
        const denom_sq = e1 * s_f + e2 * s_f * (s_f - 1.0);
        const tajima_d = if (denom_sq > 0.0) (pi_sum - theta_w) / std.math.sqrt(denom_sq) else 0.0;

        const pi_within = 0.5 * (pi0_sum + pi1_sum);
        const hudson_fst = if (pi01_sum > 0.0) 1.0 - (pi_within / pi01_sum) else 0.0;

        return SummaryStats{
            .pi = pi_sum,
            .theta_w = theta_w,
            .tajima_d = tajima_d,
            .hudson_fst = hudson_fst,
            .seg_sites = seg_sites,
            .num_trees = num_trees,
            .total_branch_length_sum = total_branch_length_sum,
        };
    }
};
