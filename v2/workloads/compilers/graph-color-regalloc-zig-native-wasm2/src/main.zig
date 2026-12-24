// Chaitin-style simplify-and-select interference graph coloring register allocator with spill accounting.

export fn benchmark() u32 {
    const num_vregs: usize = 32;
    const num_colors: u32 = 8;

    var orig_adj: [num_vregs]u32 = @splat(0);
    var adj: [num_vregs]u32 = undefined;
    var spill_cost: [num_vregs]u32 = undefined;

    var rng: u32 = 0x4242_7788;
    for (0..num_vregs) |i| {
        rng = rng *% 1664525 +% 1013904223;
        spill_cost[i] = ((rng >> 16) % 50) + 1;
        for (i + 1..num_vregs) |j| {
            rng = rng *% 1664525 +% 1013904223;
            if ((rng >> 28) < 5) {
                orig_adj[i] |= @as(u32, 1) << @as(u5, @intCast(j));
                orig_adj[j] |= @as(u32, 1) << @as(u5, @intCast(i));
            }
        }
    }

    @memcpy(&adj, &orig_adj);

    var stack: [num_vregs]usize = undefined;
    var removed: [num_vregs]bool = @splat(false);
    var sp: usize = 0;

    // Simplify phase: pick degree < K node, otherwise lowest spill-cost/degree heuristic
    while (sp < num_vregs) {
        var chosen: usize = num_vregs;
        for (0..num_vregs) |v| {
            if (!removed[v] and @popCount(adj[v]) < num_colors) {
                chosen = v;
                break;
            }
        }
        if (chosen == num_vregs) {
            var best_metric: u32 = 0xFFFF_FFFF;
            for (0..num_vregs) |v| {
                if (removed[v]) continue;
                const deg: u32 = @popCount(adj[v]) + 1;
                const metric = (spill_cost[v] *% 16) / deg;
                if (metric < best_metric) {
                    best_metric = metric;
                    chosen = v;
                }
            }
        }

        removed[chosen] = true;
        stack[sp] = chosen;
        sp += 1;
        const bit = ~(@as(u32, 1) << @as(u5, @intCast(chosen)));
        for (0..num_vregs) |v| {
            adj[v] &= bit;
        }
    }

    // Select phase: pop from stack and assign lowest available color or spill
    var color: [num_vregs]u8 = @splat(255);
    var spills: u32 = 0;
    var hash: u32 = 0x811C_9DC5;

    while (sp > 0) {
        sp -= 1;
        const v = stack[sp];
        var used_colors: u32 = 0;
        const neighbors = orig_adj[v];
        for (0..num_vregs) |u| {
            if ((neighbors & (@as(u32, 1) << @as(u5, @intCast(u)))) != 0 and color[u] < num_colors) {
                used_colors |= @as(u32, 1) << @as(u5, @intCast(color[u]));
            }
        }
        var assigned: u8 = 255;
        for (0..num_colors) |c| {
            if ((used_colors & (@as(u32, 1) << @as(u5, @intCast(c)))) == 0) {
                assigned = @intCast(c);
                break;
            }
        }
        if (assigned == 255) {
            spills +%= spill_cost[v];
        } else {
            color[v] = assigned;
        }
        hash ^= (@as(u32, assigned) << 8) +% @as(u32, @intCast(v));
        hash *%= 0x0100_0193;
    }

    return hash ^ (spills << 16);
}
