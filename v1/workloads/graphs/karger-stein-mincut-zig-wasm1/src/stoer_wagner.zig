const std = @import("std");
const graph = @import("graph.zig");
const DenseGraph = graph.DenseGraph;
const MAX_N = graph.MAX_N;

/// Exact deterministic Stoer-Wagner global minimum cut for validation.
pub fn stoerWagnerExact(src: *const DenseGraph) u32 {
    const n = src.n;
    if (n <= 1) return 0;

    var w: [MAX_N * MAX_N]u32 = src.w;
    var active: [MAX_N]bool = @splat(true);
    var best_cut: u32 = std.math.maxInt(u32);

    var phase: usize = 0;
    while (phase < n - 1) : (phase += 1) {
        var added: [MAX_N]bool = @splat(false);
        var key: [MAX_N]u32 = @splat(0);

        var prev: usize = 0;
        var last: usize = 0;
        var cut_of_phase: u32 = 0;

        // Number of currently active vertices is n - phase
        const rem = n - phase;
        for (0..rem) |step| {
            var sel: usize = MAX_N;
            var max_k: u32 = 0;
            for (0..n) |v| {
                if (active[v] and !added[v]) {
                    if (sel == MAX_N or key[v] > max_k) {
                        sel = v;
                        max_k = key[v];
                    }
                }
            }
            added[sel] = true;
            if (step + 1 == rem) {
                last = sel;
                cut_of_phase = key[sel];
                if (cut_of_phase < best_cut) {
                    best_cut = cut_of_phase;
                }
            } else {
                prev = sel;
                for (0..n) |v| {
                    if (active[v] and !added[v]) {
                        key[v] += w[sel * MAX_N + v];
                    }
                }
            }
        }

        // Merge `last` into `prev`
        active[last] = false;
        for (0..n) |v| {
            if (active[v] and v != prev) {
                w[prev * MAX_N + v] += w[last * MAX_N + v];
                w[v * MAX_N + prev] = w[prev * MAX_N + v];
            }
        }
    }

    return best_cut;
}
