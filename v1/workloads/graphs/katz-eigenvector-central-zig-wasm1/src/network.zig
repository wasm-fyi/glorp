const std = @import("std");

pub const MAX_N: usize = 320;
pub const MAX_E: usize = 8192;

pub const SocialNetwork = struct {
    n: usize,
    m: usize,
    offsets: [MAX_N + 1]u32,
    neighbors: [MAX_E]u32,
    weights: [MAX_E]f32,

    pub fn buildFromEdges(n: usize, raw_u: []const u32, raw_v: []const u32, raw_w: []const f32) SocialNetwork {
        var net = SocialNetwork{
            .n = n,
            .m = raw_u.len * 2,
            .offsets = @splat(0),
            .neighbors = @splat(0),
            .weights = @splat(0.0),
        };
        var deg: [MAX_N]u32 = @splat(0);
        for (raw_u, raw_v) |u, v| {
            deg[u] += 1;
            deg[v] += 1;
        }
        var sum: u32 = 0;
        for (0..n) |i| {
            net.offsets[i] = sum;
            sum += deg[i];
        }
        net.offsets[n] = sum;
        net.m = sum;

        var cur = net.offsets;
        for (raw_u, raw_v, raw_w) |u, v, w| {
            const pu = cur[u];
            net.neighbors[pu] = v;
            net.weights[pu] = w;
            cur[u] = pu + 1;

            const pv = cur[v];
            net.neighbors[pv] = u;
            net.weights[pv] = w;
            cur[v] = pv + 1;
        }
        return net;
    }

    pub fn spmv(self: *const SocialNetwork, x: []const f32, y: []f32) void {
        for (0..self.n) |u| {
            const s = self.offsets[u];
            const e = self.offsets[u + 1];
            var acc: f32 = 0.0;
            for (s..e) |idx| {
                acc += self.weights[idx] * x[self.neighbors[idx]];
            }
            y[u] = acc;
        }
    }
};

/// Preferential-attachment social network with m0=4 seed clique and m_links=3 per newcomer.
pub fn genScaleFreeSocial(n: usize, seed: u64, alloc: std.mem.Allocator) SocialNetwork {
    var rng = std.Random.SplitMix64.init(seed);
    var raw_u = alloc.alloc(u32, n * 4) catch unreachable;
    var raw_v = alloc.alloc(u32, n * 4) catch unreachable;
    var raw_w = alloc.alloc(f32, n * 4) catch unreachable;
    var pool = alloc.alloc(u32, n * 8) catch unreachable;

    var edge_cnt: usize = 0;
    var pool_len: usize = 0;

    // Seed K_4
    const m0: usize = 4;
    for (0..m0) |i| {
        for (i + 1..m0) |j| {
            raw_u[edge_cnt] = @intCast(i);
            raw_v[edge_cnt] = @intCast(j);
            raw_w[edge_cnt] = 1.0;
            edge_cnt += 1;
            pool[pool_len] = @intCast(i);
            pool[pool_len + 1] = @intCast(j);
            pool_len += 2;
        }
    }

    var seen: [MAX_N]u32 = @splat(0);
    for (m0..n) |u| {
        var added: usize = 0;
        var tries: usize = 0;
        while (added < 3 and tries < 32) : (tries += 1) {
            const v = pool[@intCast(rng.next() % pool_len)];
            if (v != u and seen[v] != @as(u32, @intCast(u + 1))) {
                seen[v] = @intCast(u + 1);
                raw_u[edge_cnt] = @intCast(u);
                raw_v[edge_cnt] = v;
                raw_w[edge_cnt] = 1.0 + 0.1 * @as(f32, @floatFromInt(rng.next() % 5));
                edge_cnt += 1;
                pool[pool_len] = @intCast(u);
                pool[pool_len + 1] = v;
                pool_len += 2;
                added += 1;
            }
        }
    }

    return SocialNetwork.buildFromEdges(n, raw_u[0..edge_cnt], raw_v[0..edge_cnt], raw_w[0..edge_cnt]);
}

/// Watts-Strogatz-style connected small-world social ring with random shortcut ties.
pub fn genSmallWorldSocial(n: usize, seed: u64, alloc: std.mem.Allocator) SocialNetwork {
    var rng = std.Random.SplitMix64.init(seed);
    var raw_u = alloc.alloc(u32, n * 4) catch unreachable;
    var raw_v = alloc.alloc(u32, n * 4) catch unreachable;
    var raw_w = alloc.alloc(f32, n * 4) catch unreachable;

    var edge_cnt: usize = 0;
    for (0..n) |u| {
        // Connected ring + second-nearest neighbor
        for (1..3) |step| {
            var v = (u + step) % n;
            if (step == 2 and (rng.next() & 7) == 0) {
                v = @intCast(rng.next() % n);
                if (v == u) v = (u + 2) % n;
            }
            raw_u[edge_cnt] = @intCast(u);
            raw_v[edge_cnt] = @intCast(v);
            raw_w[edge_cnt] = 1.0;
            edge_cnt += 1;
        }
    }

    return SocialNetwork.buildFromEdges(n, raw_u[0..edge_cnt], raw_v[0..edge_cnt], raw_w[0..edge_cnt]);
}

/// Modular multi-club social network with inter-club brokers.
pub fn genMultiClubSocial(clubs: usize, club_sz: usize, seed: u64, alloc: std.mem.Allocator) SocialNetwork {
    var rng = std.Random.SplitMix64.init(seed);
    const n = clubs * club_sz;
    var raw_u = alloc.alloc(u32, n * 6) catch unreachable;
    var raw_v = alloc.alloc(u32, n * 6) catch unreachable;
    var raw_w = alloc.alloc(f32, n * 6) catch unreachable;

    var edge_cnt: usize = 0;
    for (0..clubs) |c| {
        const base = c * club_sz;
        for (0..club_sz) |i| {
            for (i + 1..club_sz) |j| {
                if (i == 0 or (rng.next() % 5) < 2) {
                    raw_u[edge_cnt] = @intCast(base + i);
                    raw_v[edge_cnt] = @intCast(base + j);
                    raw_w[edge_cnt] = if (i == 0) 1.5 else 1.0;
                    edge_cnt += 1;
                }
            }
        }
        // Broker links to next club
        const next_base = ((c + 1) % clubs) * club_sz;
        raw_u[edge_cnt] = @intCast(base);
        raw_v[edge_cnt] = @intCast(next_base + 1);
        raw_w[edge_cnt] = 1.25;
        edge_cnt += 1;
    }

    return SocialNetwork.buildFromEdges(n, raw_u[0..edge_cnt], raw_v[0..edge_cnt], raw_w[0..edge_cnt]);
}
