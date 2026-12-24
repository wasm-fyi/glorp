const V: usize = 128;
const MAX_DEG: usize = 8;

var adj: [V * MAX_DEG]u16 = undefined;
var deg: [V]u8 = undefined;
var color: [V]i8 = undefined;
var color_snap: [V]i8 = undefined;
var dist: [V]i16 = undefined;
var queue: [V]u16 = undefined;

fn addEdge(u: usize, v: usize) void {
    if (deg[u] < MAX_DEG and deg[v] < MAX_DEG) {
        adj[u * MAX_DEG + deg[u]] = @intCast(v);
        deg[u] += 1;
        adj[v * MAX_DEG + deg[v]] = @intCast(u);
        deg[v] += 1;
    }
}

export fn benchmark() u32 {
    var rng: u32 = 0x99887766;
    var acc: u32 = 0x811c9dc5;

    for (0..6) |trial| {
        for (0..V) |u| deg[u] = 0;

        // Build an undirected graph: bipartite on even trials, odd-cycle perturbed on odd trials.
        for (0..V) |u| {
            for (0..3) |_| {
                rng = rng *% 1664525 +% 1013904223;
                var v: usize = @intCast((rng >> 16) % V);
                if ((trial & 1) == 0) {
                    // Force opposite parity so graph is bipartite.
                    if ((v & 1) == (u & 1)) v ^= 1;
                } else {
                    if (v == u) v = (u + 1) % V;
                }
                addEdge(u, v);
            }
        }

        // Bipartite 2-coloring via BFS.
        for (0..V) |u| color[u] = -1;
        var is_bip: u32 = 1;
        for (0..V) |s| {
            if (color[s] != -1) continue;
            var head: usize = 0;
            var tail: usize = 0;
            color[s] = 0;
            queue[tail] = @intCast(s);
            tail += 1;
            while (head < tail) {
                const u: usize = queue[head];
                head += 1;
                const d: usize = deg[u];
                for (0..d) |k| {
                    const w: usize = adj[u * MAX_DEG + k];
                    if (color[w] == -1) {
                        color[w] = 1 - color[u];
                        queue[tail] = @intCast(w);
                        tail += 1;
                    } else if (color[w] == color[u]) {
                        is_bip = 0;
                    }
                }
            }
        }

        // Multi-source BFS diameter lower bound from 16 sampled sources.
        var max_diam: i16 = 0;
        for (0..16) |k| {
            const src = k * 8;
            for (0..V) |u| dist[u] = -1;
            var head: usize = 0;
            var tail: usize = 0;
            dist[src] = 0;
            queue[tail] = @intCast(src);
            tail += 1;
            while (head < tail) {
                const u: usize = queue[head];
                head += 1;
                if (dist[u] > max_diam) max_diam = dist[u];
                const d: usize = deg[u];
                for (0..d) |j| {
                    const w: usize = adj[u * MAX_DEG + j];
                    if (dist[w] == -1) {
                        dist[w] = dist[u] + 1;
                        queue[tail] = @intCast(w);
                        tail += 1;
                    }
                }
            }
        }

        @memcpy(color_snap[0..V], color[0..V]);
        acc = (acc *% 16777619) ^ (is_bip << 16) ^ @as(u32, @intCast(max_diam));
        for (0..V) |u| {
            acc = (acc *% 33) ^ @as(u32, @bitCast(@as(i32, color_snap[u])));
        }
    }
    return acc;
}
