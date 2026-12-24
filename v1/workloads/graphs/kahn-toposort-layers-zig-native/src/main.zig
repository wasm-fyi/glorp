const V: usize = 128;
const OUT_DEG: usize = 4;
const E: usize = V * OUT_DEG;

var adj: [E]u16 = undefined;
var deg: [V]u8 = undefined;
var indeg: [V]u16 = undefined;
var indeg_work: [V]u16 = undefined;
var task_cost: [V]u32 = undefined;
var depth: [V]u32 = undefined;
var layer: [V]u16 = undefined;
var queue: [V]u16 = undefined;

export fn benchmark() u32 {
    var rng: u32 = 0x1234abcd;
    var acc: u32 = 0x811c9dc5;

    for (0..10) |_| {
        for (0..V) |u| {
            deg[u] = 0;
            indeg[u] = 0;
            depth[u] = 0;
            layer[u] = 0;
            rng = rng *% 1664525 +% 1013904223;
            task_cost[u] = 5 + ((rng >> 20) % 40);
        }

        // Build a synthetic DAG (only edges u -> v with u < v).
        for (0..V - 1) |u| {
            const rem = V - 1 - u;
            const d: usize = if (rem < OUT_DEG) rem else OUT_DEG;
            deg[u] = @intCast(d);
            for (0..d) |k| {
                rng = rng *% 1664525 +% 1013904223;
                const v = u + 1 + ((rng >> 16) % rem);
                adj[u * OUT_DEG + k] = @intCast(v);
                indeg[v] += 1;
            }
        }

        @memcpy(indeg_work[0..V], indeg[0..V]);

        var head: usize = 0;
        var tail: usize = 0;
        for (0..V) |u| {
            if (indeg_work[u] == 0) {
                queue[tail] = @intCast(u);
                tail += 1;
                depth[u] = task_cost[u];
                layer[u] = 0;
            }
        }

        var max_crit: u32 = 0;
        var max_layer: u16 = 0;
        while (head < tail) {
            const u: usize = queue[head];
            head += 1;
            if (depth[u] > max_crit) max_crit = depth[u];
            if (layer[u] > max_layer) max_layer = layer[u];

            const d: usize = deg[u];
            for (0..d) |k| {
                const v: usize = adj[u * OUT_DEG + k];
                const cand_d = depth[u] + task_cost[v];
                if (cand_d > depth[v]) depth[v] = cand_d;
                if (layer[u] + 1 > layer[v]) layer[v] = layer[u] + 1;
                indeg_work[v] -= 1;
                if (indeg_work[v] == 0) {
                    queue[tail] = @intCast(v);
                    tail += 1;
                }
            }
        }

        acc = (acc *% 16777619) ^ max_crit ^ (@as(u32, max_layer) << 16) ^ @as(u32, @intCast(tail));
    }
    return acc;
}
