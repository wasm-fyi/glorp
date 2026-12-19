pub const MAX_V: usize = 128;
pub const MAX_E: usize = 1536;

pub const Edge = struct {
    u: u16,
    v: u16,
    w: i64,
};

pub const Graph = struct {
    n: usize,
    m: usize,
    edges: [MAX_E]Edge,
    row_ptr: [MAX_V + 1]u32,
    edge_idx: [MAX_E]u16,

    pub fn reset(self: *Graph, n: usize) void {
        self.n = @min(n, MAX_V);
        self.m = 0;
    }

    pub fn addEdge(self: *Graph, u: usize, v: usize, w: i64) void {
        if (self.m >= MAX_E or u >= self.n or v >= self.n) return;
        self.edges[self.m] = .{
            .u = @intCast(u),
            .v = @intCast(v),
            .w = w,
        };
        self.m += 1;
    }

    pub fn finalize(self: *Graph) void {
        for (0..self.n + 1) |i| {
            self.row_ptr[i] = 0;
        }
        for (0..self.m) |i| {
            self.row_ptr[self.edges[i].u + 1] += 1;
        }
        for (0..self.n) |i| {
            self.row_ptr[i + 1] += self.row_ptr[i];
        }
        var pos: [MAX_V]u32 = undefined;
        for (0..self.n) |i| {
            pos[i] = self.row_ptr[i];
        }
        for (0..self.m) |i| {
            const u = self.edges[i].u;
            self.edge_idx[pos[u]] = @intCast(i);
            pos[u] += 1;
        }
    }
};

pub inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn buildKnownPlantedGraph(g: *Graph) void {
    g.reset(12);
    // Known minimum cycle: 2 -> 3 -> 4 -> 2 with total weight -7 (mean -7/3)
    g.addEdge(0, 1, 5);
    g.addEdge(1, 2, 4);
    g.addEdge(2, 3, -4);
    g.addEdge(3, 4, -5);
    g.addEdge(4, 2, 2);
    g.addEdge(4, 5, 3);
    g.addEdge(5, 0, -1);
    // Second higher-mean cycle: 6 -> 7 -> 8 -> 6 with mean +2/3
    g.addEdge(6, 7, 1);
    g.addEdge(7, 8, -2);
    g.addEdge(8, 6, 3);
    g.addEdge(5, 6, 2);
    // Bridge to sink cluster 9..11
    g.addEdge(8, 9, 1);
    g.addEdge(9, 10, 0);
    g.addEdge(10, 11, 0);
    g.addEdge(11, 9, -2); // mean -2/3 (> -7/3)
    g.finalize();
}

pub fn buildMultiSccWeightedGraph(g: *Graph, n: usize, num_sccs: usize, seed: u64) void {
    g.reset(n);
    var rng = seed;
    const per_scc = n / num_sccs;

    for (0..num_sccs) |s| {
        const start = s * per_scc;
        const end = if (s + 1 == num_sccs) n else (s + 1) * per_scc;
        const span = end - start;

        // Directed Hamiltonian cycle inside SCC to guarantee strong connectivity
        for (0..span) |off| {
            const u = start + off;
            const v = start + ((off + 1) % span);
            const r = splitmix64(&rng);
            const w: i64 = @as(i64, @intCast(r % 41)) - 12;
            g.addEdge(u, v, w);
        }

        // Dense internal chords
        for (start..end) |u| {
            const deg: usize = @intCast(3 + (splitmix64(&rng) % 4));
            for (0..deg) |_| {
                const v = start + @as(usize, @intCast(splitmix64(&rng) % span));
                if (v != u) {
                    const r = splitmix64(&rng);
                    const w: i64 = @as(i64, @intCast(r % 65)) - 20;
                    g.addEdge(u, v, w);
                }
            }
        }

        // Forward DAG bridges to later SCCs (must not merge SCCs)
        if (s + 1 < num_sccs) {
            const next_start = (s + 1) * per_scc;
            const next_end = if (s + 2 == num_sccs) n else (s + 2) * per_scc;
            const u = start + @as(usize, @intCast(splitmix64(&rng) % span));
            const v = next_start + @as(usize, @intCast(splitmix64(&rng) % (next_end - next_start)));
            g.addEdge(u, v, -50);
        }
    }
    g.finalize();
}
