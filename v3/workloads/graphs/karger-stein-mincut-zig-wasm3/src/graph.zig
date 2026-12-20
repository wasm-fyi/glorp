const std = @import("std");

pub const MAX_N: usize = 64;
pub const Vec4u = @Vector(4, u32);

pub const DenseGraph = struct {
    n: usize,
    // Row-major padded to MAX_N (multiple of 4) for 16-byte aligned SIMD128 operations
    w: [MAX_N * MAX_N]u32 align(16),
    deg: [MAX_N]u32 align(16),
    total_weight: u64,

    pub fn init(n: usize) DenseGraph {
        var g = DenseGraph{
            .n = n,
            .w = @splat(0),
            .deg = @splat(0),
            .total_weight = 0,
        };
        _ = &g;
        return g;
    }

    pub fn addEdge(self: *DenseGraph, u: usize, v: usize, weight: u32) void {
        if (u == v or weight == 0) return;
        self.w[u * MAX_N + v] += weight;
        self.w[v * MAX_N + u] += weight;
        self.deg[u] += weight;
        self.deg[v] += weight;
        self.total_weight += weight;
    }

    /// Contract vertex `v` into `u` in an active-prefix graph of size `cur_n`.
    /// Swaps `v` with the last active vertex `cur_n - 1` so active vertices stay contiguous `[0..cur_n-1)`.
    pub fn contractAndSwapLast(self: *DenseGraph, u_in: usize, v_in: usize, cur_n: usize) usize {
        var u = u_in;
        var v = v_in;
        if (u == v) return cur_n;
        if (u > v) {
            const tmp = u;
            u = v;
            v = tmp;
        }
        const last = cur_n - 1;

        // First move `v` to `last` if v != last, keeping u < last.
        // Note: since u < v <= last, u != last!
        if (v != last) {
            self.swapVertices(v, last, cur_n);
            v = last;
        }

        // Now merge row/col `last` into `u` using SIMD128
        const uv_w = self.w[u * MAX_N + last];
        self.total_weight -= uv_w;

        const row_u = self.w[u * MAX_N ..][0..MAX_N];
        const row_v = self.w[last * MAX_N ..][0..MAX_N];

        var k: usize = 0;
        while (k < MAX_N) : (k += 4) {
            const vu: Vec4u = row_u[k..][0..4].*;
            const vv: Vec4u = row_v[k..][0..4].*;
            row_u[k..][0..4].* = vu + vv;
            row_v[k..][0..4].* = @splat(0);
        }
        // Remove self-loop on u
        self.w[u * MAX_N + u] = 0;

        // Update symmetric column entries for active vertices k in [0..last)
        for (0..last) |idx| {
            if (idx == u) continue;
            self.w[idx * MAX_N + u] = self.w[u * MAX_N + idx];
            self.w[idx * MAX_N + last] = 0;
        }

        // Recompute deg[u] via SIMD horizontal sum; zero deg[last]
        var sum_vec: Vec4u = @splat(0);
        k = 0;
        while (k < MAX_N) : (k += 4) {
            const vu: Vec4u = row_u[k..][0..4].*;
            sum_vec += vu;
        }
        self.deg[u] = @reduce(.Add, sum_vec);
        self.deg[last] = 0;

        return last;
    }

    fn swapVertices(self: *DenseGraph, a: usize, b: usize, cur_n: usize) void {
        if (a == b) return;
        const row_a = self.w[a * MAX_N ..][0..MAX_N];
        const row_b = self.w[b * MAX_N ..][0..MAX_N];
        var k: usize = 0;
        while (k < MAX_N) : (k += 4) {
            const va: Vec4u = row_a[k..][0..4].*;
            const vb: Vec4u = row_b[k..][0..4].*;
            row_a[k..][0..4].* = vb;
            row_b[k..][0..4].* = va;
        }
        for (0..cur_n) |r| {
            const col_a = self.w[r * MAX_N + a];
            const col_b = self.w[r * MAX_N + b];
            self.w[r * MAX_N + a] = col_b;
            self.w[r * MAX_N + b] = col_a;
        }
        const da = self.deg[a];
        self.deg[a] = self.deg[b];
        self.deg[b] = da;
    }
};

/// Case 1: Asymmetric two-clique barbell joined by a known bridge cut.
pub fn genTwoCliqueBarbell(n_left: usize, n_right: usize, bridge_w: u32, seed: u64) DenseGraph {
    var rng = std.Random.SplitMix64.init(seed);
    const n = n_left + n_right;
    var g = DenseGraph.init(n);

    for (0..n_left) |i| {
        for (i + 1..n_left) |j| {
            const w: u32 = 3 + @as(u32, @truncate(rng.next() & 3));
            g.addEdge(i, j, w);
        }
    }
    for (n_left..n) |i| {
        for (i + 1..n) |j| {
            const w: u32 = 3 + @as(u32, @truncate(rng.next() & 3));
            g.addEdge(i, j, w);
        }
    }
    // Sparse bridges across cut (total weight = bridge_w)
    g.addEdge(0, n_left, 1);
    if (bridge_w > 1) {
        g.addEdge(n_left - 1, n - 1, bridge_w - 1);
    }
    return g;
}

/// Case 2: 3-cluster stochastic block model with weighted intra-cluster cliques and weak bridges.
pub fn genThreeClusterSbm(cluster_sz: usize, seed: u64) DenseGraph {
    var rng = std.Random.SplitMix64.init(seed);
    const n = cluster_sz * 3;
    var g = DenseGraph.init(n);

    for (0..3) |c| {
        const base = c * cluster_sz;
        for (0..cluster_sz) |i| {
            for (i + 1..cluster_sz) |j| {
                if ((rng.next() % 10) < 7) {
                    const w: u32 = 2 + @as(u32, @truncate(rng.next() % 4));
                    g.addEdge(base + i, base + j, w);
                }
            }
        }
    }
    // Connect cluster 0 <-> 1 weakly (cut = 4) and 1 <-> 2 moderately (cut = 7)
    g.addEdge(0, cluster_sz, 2);
    g.addEdge(1, cluster_sz + 1, 2);
    g.addEdge(cluster_sz + 2, 2 * cluster_sz, 3);
    g.addEdge(cluster_sz + 3, 2 * cluster_sz + 1, 4);
    return g;
}

/// Case 3: Weighted 2D grid / torus (rows * cols <= 64).
pub fn genWeightedGrid(rows: usize, cols: usize, seed: u64) DenseGraph {
    var rng = std.Random.SplitMix64.init(seed);
    var g = DenseGraph.init(rows * cols);
    for (0..rows) |r| {
        for (0..cols) |c| {
            const u = r * cols + c;
            if (r + 1 < rows) {
                const v = (r + 1) * cols + c;
                g.addEdge(u, v, 2 + @as(u32, @truncate(rng.next() % 3)));
            }
            if (c + 1 < cols) {
                const v = r * cols + (c + 1);
                g.addEdge(u, v, 2 + @as(u32, @truncate(rng.next() % 3)));
            }
            // Weak corner-cut diagonal on interior
            if (r > 0 and c > 0 and r + 1 < rows and c + 1 < cols and (rng.next() & 3) == 0) {
                g.addEdge(u, (r + 1) * cols + (c + 1), 1);
            }
        }
    }
    return g;
}

/// Case 4: Dense weighted expander with a planted sparse 4-node ear cut.
pub fn genPlantedEarCut(n: usize, ear_sz: usize, seed: u64) DenseGraph {
    var rng = std.Random.SplitMix64.init(seed);
    var g = DenseGraph.init(n);
    const core = n - ear_sz;
    for (0..core) |i| {
        for (i + 1..core) |j| {
            if ((rng.next() % 5) < 3) {
                g.addEdge(i, j, 2 + @as(u32, @truncate(rng.next() % 5)));
            }
        }
    }
    for (core..n) |i| {
        for (i + 1..n) |j| {
            g.addEdge(i, j, 6);
        }
    }
    // Exactly 5 total weight connecting ear to core
    g.addEdge(0, core, 2);
    g.addEdge(1, core + 1, 3);
    return g;
}
