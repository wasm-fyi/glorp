const V: usize = 96;
const E: usize = 384;

var edge_u: [E]u8 = undefined;
var edge_v: [E]u8 = undefined;
var edge_w: [E]u16 = undefined;
var work_w: [E]u16 = undefined;
var edge_ord: [E]u16 = undefined;
var parent: [V]u8 = undefined;
var rank: [V]u8 = undefined;

fn findRoot(x_in: u8) u8 {
    var x = x_in;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

export fn benchmark() u32 {
    var rng: u32 = 0x336699cc;
    var acc: u32 = 0x811c9dc5;

    for (0..6) |_| {
        for (0..E) |i| {
            rng = rng *% 1664525 +% 1013904223;
            const u: u8 = @intCast((rng >> 16) % V);
            rng = rng *% 1664525 +% 1013904223;
            var v: u8 = @intCast((rng >> 16) % V);
            if (v == u) v = @intCast((@as(usize, u) + 1) % V);
            rng = rng *% 1664525 +% 1013904223;
            edge_u[i] = u;
            edge_v[i] = v;
            edge_w[i] = @intCast(1 + ((rng >> 16) % 2048));
            edge_ord[i] = @intCast(i);
        }

        @memcpy(work_w[0..E], edge_w[0..E]);

        // Shell sort edge indices by weight.
        var gap: usize = E / 2;
        while (gap > 0) : (gap /= 2) {
            var i = gap;
            while (i < E) : (i += 1) {
                const idx = edge_ord[i];
                const kw = work_w[idx];
                var j = i;
                while (j >= gap and work_w[edge_ord[j - gap]] > kw) : (j -= gap) {
                    edge_ord[j] = edge_ord[j - gap];
                }
                edge_ord[j] = idx;
            }
        }

        for (0..V) |i| {
            parent[i] = @intCast(i);
            rank[i] = 0;
        }

        var mst_weight: u32 = 0;
        var edges_used: u32 = 0;
        for (0..E) |k| {
            const idx = edge_ord[k];
            const ru = findRoot(edge_u[idx]);
            const rv = findRoot(edge_v[idx]);
            if (ru != rv) {
                if (rank[ru] < rank[rv]) {
                    parent[ru] = rv;
                } else if (rank[ru] > rank[rv]) {
                    parent[rv] = ru;
                } else {
                    parent[rv] = ru;
                    rank[ru] += 1;
                }
                mst_weight +%= work_w[idx];
                edges_used +%= 1;
                if (edges_used == V - 1) break;
            }
        }
        acc = (acc *% 16777619) ^ mst_weight ^ (edges_used << 16);
    }
    return acc;
}
