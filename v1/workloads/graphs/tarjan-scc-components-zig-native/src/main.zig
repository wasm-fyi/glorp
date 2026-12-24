const V: usize = 128;
const OUT_DEG: usize = 4;
const E: usize = V * OUT_DEG;

var adj: [E]u16 = undefined;
var adj_work: [E]u16 = undefined;
var disc: [V]u16 = undefined;
var low: [V]u16 = undefined;
var comp_id: [V]u16 = undefined;
var on_stack: [V]u8 = undefined;
var tarjan_stack: [V]u16 = undefined;
var dfs_node: [V]u16 = undefined;
var dfs_edge: [V]u8 = undefined;

export fn benchmark() u32 {
    var rng: u32 = 0x55aa1122;
    for (0..V) |u| {
        for (0..OUT_DEG) |k| {
            rng = rng *% 1664525 +% 1013904223;
            // Cluster edges with occasional cross-cluster jumps to produce non-trivial SCCs.
            const target: usize = if ((rng & 3) != 0)
                ((u & ~@as(usize, 15)) | ((rng >> 20) & 15))
            else
                @intCast((rng >> 20) % V);
            adj[u * OUT_DEG + k] = @intCast(target);
        }
    }

    @memcpy(adj_work[0..E], adj[0..E]);

    for (0..V) |i| {
        disc[i] = 0;
        low[i] = 0;
        comp_id[i] = 0;
        on_stack[i] = 0;
    }

    var timer: u16 = 0;
    var scc_cnt: u16 = 0;
    var t_top: usize = 0;

    for (0..V) |root| {
        if (disc[root] != 0) continue;
        var sp: usize = 0;
        dfs_node[0] = @intCast(root);
        dfs_edge[0] = 0;
        sp = 1;

        while (sp > 0) {
            const top = sp - 1;
            const u: usize = dfs_node[top];
            if (dfs_edge[top] == 0 and disc[u] == 0) {
                timer += 1;
                disc[u] = timer;
                low[u] = timer;
                tarjan_stack[t_top] = @intCast(u);
                t_top += 1;
                on_stack[u] = 1;
            }

            if (dfs_edge[top] < OUT_DEG) {
                const k: usize = dfs_edge[top];
                dfs_edge[top] += 1;
                const w: usize = adj_work[u * OUT_DEG + k];
                if (disc[w] == 0) {
                    dfs_node[sp] = @intCast(w);
                    dfs_edge[sp] = 0;
                    sp += 1;
                } else if (on_stack[w] != 0 and disc[w] < low[u]) {
                    low[u] = disc[w];
                }
            } else {
                sp -= 1;
                if (sp > 0) {
                    const p: usize = dfs_node[sp - 1];
                    if (low[u] < low[p]) low[p] = low[u];
                }
                if (low[u] == disc[u]) {
                    scc_cnt += 1;
                    while (t_top > 0) {
                        t_top -= 1;
                        const w: usize = tarjan_stack[t_top];
                        on_stack[w] = 0;
                        comp_id[w] = scc_cnt;
                        if (w == u) break;
                    }
                }
            }
        }
    }

    // Count condensation DAG edges between distinct SCCs.
    var cond_edges: u32 = 0;
    var h: u32 = @as(u32, scc_cnt) *% 2654435761;
    for (0..V) |u| {
        h = (h *% 16777619) ^ comp_id[u];
        for (0..OUT_DEG) |k| {
            const w: usize = adj_work[u * OUT_DEG + k];
            if (comp_id[u] != comp_id[w]) cond_edges +%= 1;
        }
    }
    return h ^ (cond_edges *% 65521);
}
