const std = @import("std");
const affinity = @import("affinity.zig");

pub const ClusterResult = struct {
    assignments: []u8,
    inertia: f32,
    purity: f32,
    ncut: f32,
};

fn sqDist(a: []const f32, b: []const f32) f32 {
    var s: f32 = 0.0;
    for (0..a.len) |d| {
        const diff = a[d] - b[d];
        s += diff * diff;
    }
    return s;
}

/// Runs K-Means++ initialization + Lloyd iterations over row-normalized spectral rows `Y`
/// with multiple restarts, returning the lowest-inertia clustering + purity + Normalized Cut.
pub fn runKMeansPlusPlus(
    alloc: std.mem.Allocator,
    rows: []const f32,
    n: usize,
    k: usize,
    true_labels: []const u8,
    degrees: []const f32,
    seed: u64,
) !ClusterResult {
    const centroids = try alloc.alloc(f32, k * k);
    const min_d2 = try alloc.alloc(f32, n);
    const counts = try alloc.alloc(usize, k);
    const best_assign = try alloc.alloc(u8, n);
    const cur_assign = try alloc.alloc(u8, n);
    var best_inertia: f32 = std.math.inf(f32);
    var rng = affinity.Rng.init(seed);

    const num_restarts: usize = 6;
    for (0..num_restarts) |_| {
        // K-Means++ seeding
        const c0 = @as(usize, @intCast(rng.nextU64() % n));
        @memcpy(centroids[0..k], rows[c0 * k ..][0..k]);

        for (1..k) |c_idx| {
            var total_d2: f32 = 0.0;
            for (0..n) |i| {
                const ri = rows[i * k ..][0..k];
                var d2 = std.math.inf(f32);
                for (0..c_idx) |prev| {
                    const dist = sqDist(ri, centroids[prev * k ..][0..k]);
                    if (dist < d2) d2 = dist;
                }
                min_d2[i] = d2;
                total_d2 += d2;
            }
            const target = rng.nextUnit() * total_d2;
            var cum: f32 = 0.0;
            var chosen = n - 1;
            for (0..n) |i| {
                cum += min_d2[i];
                if (cum >= target) {
                    chosen = i;
                    break;
                }
            }
            @memcpy(centroids[c_idx * k ..][0..k], rows[chosen * k ..][0..k]);
        }

        // Lloyd iterations
        var inertia: f32 = 0.0;
        for (0..32) |_| {
            inertia = 0.0;
            var changed: usize = 0;
            for (0..n) |i| {
                const ri = rows[i * k ..][0..k];
                var best_c: usize = 0;
                var best_d = sqDist(ri, centroids[0..k]);
                for (1..k) |c| {
                    const d = sqDist(ri, centroids[c * k ..][0..k]);
                    if (d < best_d) {
                        best_d = d;
                        best_c = c;
                    }
                }
                inertia += best_d;
                if (cur_assign[i] != @as(u8, @intCast(best_c))) {
                    cur_assign[i] = @intCast(best_c);
                    changed += 1;
                }
            }
            if (changed == 0) break;

            @memset(centroids, 0.0);
            @memset(counts, 0);
            for (0..n) |i| {
                const c = cur_assign[i];
                counts[c] += 1;
                for (0..k) |d| {
                    centroids[c * k + d] += rows[i * k + d];
                }
            }
            for (0..k) |c| {
                if (counts[c] > 0) {
                    const inv_cnt = 1.0 / @as(f32, @floatFromInt(counts[c]));
                    for (0..k) |d| {
                        centroids[c * k + d] *= inv_cnt;
                    }
                }
            }
        }

        if (inertia < best_inertia) {
            best_inertia = inertia;
            @memcpy(best_assign, cur_assign);
        }
    }

    // Compute manifold clustering purity
    const contingency = try alloc.alloc(usize, k * k);
    @memset(contingency, 0);
    for (0..n) |i| {
        contingency[best_assign[i] * k + true_labels[i]] += 1;
    }
    var correct: usize = 0;
    for (0..k) |c| {
        var max_cnt: usize = 0;
        for (0..k) |t| {
            const cnt = contingency[c * k + t];
            if (cnt > max_cnt) max_cnt = cnt;
        }
        correct += max_cnt;
    }
    const purity = @as(f32, @floatFromInt(correct)) / @as(f32, @floatFromInt(n));

    // Compute Normalized Cut using normalized affinity matrix rows from $spec_mem
    const row_buf = try alloc.alloc(f32, n);
    const cut_c = try alloc.alloc(f32, k);
    const vol_c = try alloc.alloc(f32, k);
    @memset(cut_c, 0.0);
    @memset(vol_c, 0.0);
    for (0..n) |i| {
        const ci = best_assign[i];
        vol_c[ci] += degrees[i];
        affinity.spec_mem_load_row(@intCast(i), @intCast(n), @intFromPtr(row_buf.ptr));
        const sqrt_di = @sqrt(@max(degrees[i], 1.0e-12));
        for (0..n) |j| {
            if (best_assign[j] != ci) {
                const w_ij = row_buf[j] * sqrt_di * @sqrt(@max(degrees[j], 1.0e-12));
                cut_c[ci] += w_ij;
            }
        }
    }
    var ncut: f32 = 0.0;
    for (0..k) |c| {
        if (vol_c[c] > 1.0e-9) {
            ncut += cut_c[c] / vol_c[c];
        }
    }

    return .{
        .assignments = best_assign,
        .inertia = best_inertia,
        .purity = purity,
        .ncut = ncut,
    };
}
