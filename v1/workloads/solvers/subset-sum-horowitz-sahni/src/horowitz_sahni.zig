const std = @import("std");

pub const MAX_HALF = 20;
pub const MAX_HALF_SZ: usize = 1 << MAX_HALF;

pub const SubsetSumResult = struct {
    found_exact: bool,
    best_sum: u64,
    best_mask: u64,
    steps: u64,
};

inline fn packEntry(sum: u64, mask: u32) u64 {
    return (sum << 20) | @as(u64, mask);
}

inline fn entrySum(e: u64) u64 {
    return e >> 20;
}

inline fn entryMask(e: u64) u32 {
    return @intCast(e & 0xFFFFF);
}

/// Generates all 2^m subset sums of `weights[0..m]` in sorted ascending order in `O(2^m)`
/// via iterative merge of `S` and `S + w_i` (no O(N log N) comparison sort needed).
pub fn generateSortedSums(
    weights: []const u64,
    target_limit: u64,
    out_buf: []u64,
    scratch: []u64,
) usize {
    const m = weights.len;
    // If m is odd, start in scratch so final pass lands in out_buf; if even, start in out_buf.
    var cur: []u64 = if ((m & 1) == 0) out_buf else scratch;
    var nxt: []u64 = if ((m & 1) == 0) scratch else out_buf;

    cur[0] = packEntry(0, 0);
    var cur_len: usize = 1;

    for (weights, 0..) |w, bit| {
        const bit_mask: u32 = @as(u32, 1) << @intCast(bit);
        const w_shifted = w << 20;
        var i: usize = 0;
        var j: usize = 0;
        var k: usize = 0;

        while (i < cur_len and j < cur_len) {
            const a = cur[i];
            const b_sum = entrySum(cur[j]) + w;
            if (b_sum > target_limit) {
                // Remaining entries in cur[j..] + w also exceed target_limit
                j = cur_len;
                break;
            }
            const b = cur[j] + w_shifted + @as(u64, bit_mask);
            if (entrySum(a) <= b_sum) {
                nxt[k] = a;
                i += 1;
            } else {
                nxt[k] = b;
                j += 1;
            }
            k += 1;
        }
        while (i < cur_len) : (i += 1) {
            nxt[k] = cur[i];
            k += 1;
        }
        while (j < cur_len) : (j += 1) {
            const b_sum = entrySum(cur[j]) + w;
            if (b_sum > target_limit) break;
            nxt[k] = cur[j] + w_shifted + @as(u64, bit_mask);
            k += 1;
        }

        cur_len = k;
        const tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    return cur_len;
}

pub fn solveHorowitzSahni(
    nums: []const u64,
    target: u64,
    buf_a: []u64,
    buf_b: []u64,
    scratch: []u64,
) SubsetSumResult {
    const n = nums.len;
    const mid = n / 2;
    const left = nums[0..mid];
    const right = nums[mid..n];

    const len_a = generateSortedSums(left, target, buf_a, scratch);
    const len_b = generateSortedSums(right, target, buf_b, scratch);

    var i: usize = 0;
    var j_signed: isize = @intCast(len_b - 1);
    var best_sum: u64 = 0;
    var best_mask: u64 = 0;
    var steps: u64 = 0;

    while (i < len_a and j_signed >= 0) {
        steps += 1;
        const ea = buf_a[i];
        const eb = buf_b[@intCast(j_signed)];
        const sa = entrySum(ea);
        const sb = entrySum(eb);
        const total = sa + sb;

        if (total == target) {
            const full_mask = @as(u64, entryMask(ea)) | (@as(u64, entryMask(eb)) << @intCast(mid));
            return SubsetSumResult{
                .found_exact = true,
                .best_sum = target,
                .best_mask = full_mask,
                .steps = steps,
            };
        } else if (total < target) {
            if (total > best_sum) {
                best_sum = total;
                best_mask = @as(u64, entryMask(ea)) | (@as(u64, entryMask(eb)) << @intCast(mid));
            }
            i += 1;
        } else {
            j_signed -= 1;
        }
    }

    return SubsetSumResult{
        .found_exact = false,
        .best_sum = best_sum,
        .best_mask = best_mask,
        .steps = steps,
    };
}

pub fn verifyWitness(nums: []const u64, mask: u64, expected_sum: u64) bool {
    var acc: u64 = 0;
    for (nums, 0..) |v, idx| {
        if (((mask >> @intCast(idx)) & 1) != 0) {
            acc += v;
        }
    }
    return acc == expected_sum;
}
