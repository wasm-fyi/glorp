const BRANCH: usize = 4;
const MAX_NODES: usize = 341; // 1 + 4 + 16 + 64 + 256 (depth 4 tree)

var visits: [MAX_NODES]u32 = undefined;
var wins: [MAX_NODES]i32 = undefined;
var prior: [MAX_NODES]i32 = undefined;
var visits_snap: [MAX_NODES]u32 = undefined;

fn isqrt(v: u32) u32 {
    var x = v;
    var r: u32 = 0;
    var bit: u32 = 1 << 30;
    while (bit > x) bit >>= 2;
    while (bit != 0) {
        if (x >= r + bit) {
            x -= r + bit;
            r = (r >> 1) + bit;
        } else {
            r >>= 1;
        }
        bit >>= 2;
    }
    return r;
}

fn lcg(s: *u32) u32 {
    s.* = s.* *% 1664525 +% 1013904223;
    return s.*;
}

export fn benchmark() u32 {
    var rng: u32 = 0x31415927;
    for (0..MAX_NODES) |i| {
        visits[i] = 0;
        wins[i] = 0;
        prior[i] = @as(i32, @intCast((lcg(&rng) >> 20) % 200)) - 100;
    }

    // 1024 deterministic MCTS UCB-like rollouts down the branching game tree.
    var path: [5]usize = undefined;
    for (0..1024) |_| {
        var cur: usize = 0;
        var depth: usize = 0;
        path[0] = 0;

        // Selection down to depth 4 (leaf).
        while (depth < 4) : (depth += 1) {
            const first_child = cur * BRANCH + 1;
            const parent_v = visits[cur] + 1;
            const sqrt_p: i32 = @intCast(isqrt(parent_v * 64));

            var best_c: usize = first_child;
            var best_ucb: i32 = -1000000;

            for (0..BRANCH) |k| {
                const c = first_child + k;
                const cv = visits[c];
                const score: i32 = if (cv == 0)
                    50000 + prior[c]
                else
                    @divTrunc(wins[c] * 256, @as(i32, @intCast(cv))) + @divTrunc(sqrt_p * 128, @as(i32, @intCast(isqrt(cv * 16) + 1)));
                if (score > best_ucb) {
                    best_ucb = score;
                    best_c = c;
                }
            }
            cur = best_c;
            path[depth + 1] = cur;
        }

        // Deterministic rollout evaluation at leaf.
        const r = lcg(&rng);
        const leaf_val: i32 = prior[cur] + @as(i32, @intCast((r >> 24) % 81)) - 40;
        const reward: i32 = if (leaf_val >= 0) 100 else -100;

        // Backpropagation with alternating sign (zero-sum negamax).
        var sign: i32 = 1;
        var d: usize = depth + 1;
        while (d > 0) {
            d -= 1;
            const node = path[d];
            visits[node] += 1;
            wins[node] += reward * sign;
            sign = -sign;
        }
    }

    @memcpy(visits_snap[0..MAX_NODES], visits[0..MAX_NODES]);
    var best_action: u32 = 0;
    var best_v: u32 = 0;
    for (1..1 + BRANCH) |c| {
        if (visits_snap[c] > best_v) {
            best_v = visits_snap[c];
            best_action = @intCast(c);
        }
    }

    var h: u32 = best_action *% 2654435761;
    for (0..MAX_NODES) |i| {
        h = (h *% 16777619) ^ visits_snap[i] ^ @as(u32, @bitCast(wins[i]));
    }
    return h;
}
