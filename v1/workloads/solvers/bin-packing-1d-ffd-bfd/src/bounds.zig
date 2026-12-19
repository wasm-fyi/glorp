const std = @import("std");

/// Computes continuous lower bound L1 = ceil(sum(items) / cap).
pub fn lowerBoundL1(items: []const u32, cap: u32) usize {
    var sum: u64 = 0;
    for (items) |w| sum += w;
    if (sum == 0) return 0;
    return @as(usize, @intCast((sum + cap - 1) / cap));
}

/// Computes Martello & Toth (1990) L2 lower bound over sorted descending items.
pub fn lowerBoundL2(sorted_items: []const u32, cap: u32) usize {
    const l1 = lowerBoundL1(sorted_items, cap);
    if (sorted_items.len == 0) return 0;

    var best = l1;
    const half_c = cap / 2;

    // Count items strictly greater than cap / 2 (none can share a bin with each other)
    var n_gt_half: usize = 0;
    var sum_gt_half: u64 = 0;
    for (sorted_items) |w| {
        if (w > half_c) {
            n_gt_half += 1;
            sum_gt_half += w;
        } else {
            break;
        }
    }
    if (n_gt_half > best) best = n_gt_half;

    // Sweep candidate thresholds alpha = w_i for items with w_i <= cap / 2
    var prev_alpha: u32 = std.math.maxInt(u32);
    for (sorted_items) |alpha| {
        if (alpha > half_c or alpha == 0 or alpha == prev_alpha) continue;
        prev_alpha = alpha;

        const cutoff_hi = cap - alpha;
        var n1: usize = 0;
        var n2: usize = 0;
        var sum_n2: u64 = 0;
        var sum_n3: u64 = 0;

        for (sorted_items) |w| {
            if (w > cutoff_hi) {
                n1 += 1;
            } else if (w > half_c) {
                n2 += 1;
                sum_n2 += w;
            } else if (w >= alpha) {
                sum_n3 += w;
            } else {
                break;
            }
        }

        const cap_n2: u64 = @as(u64, n2) * @as(u64, cap);
        const residual_n2: u64 = if (cap_n2 > sum_n2) cap_n2 - sum_n2 else 0;
        const extra: usize = if (sum_n3 > residual_n2)
            @as(usize, @intCast((sum_n3 - residual_n2 + cap - 1) / cap))
        else
            0;
        const cand = n1 + n2 + extra;
        if (cand > best) best = cand;
    }

    return best;
}
