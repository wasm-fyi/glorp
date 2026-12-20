const std = @import("std");
const hs = @import("horowitz_sahni.zig");

var buf_a: [hs.MAX_HALF_SZ]u64 = undefined;
var buf_b: [hs.MAX_HALF_SZ]u64 = undefined;
var scratch: [hs.MAX_HALF_SZ]u64 = undefined;

const Rng = struct {
    s: u64,
    fn next(self: *Rng) u64 {
        self.s +%= 0x9e3779b97f4a7c15;
        var z = self.s;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }
};

fn buildArray(out: []u64, seed: u64, scale_mult: u64, min_val: u64, span: u64) void {
    var rng = Rng{ .s = seed };
    for (0..out.len) |i| {
        const raw = min_val + (rng.next() % span);
        out[i] = raw * scale_mult;
    }
}

export fn benchmark() u64 {
    var hasher = std.hash.XxHash64.init(0x517CC1B727220A95);
    var nums: [40]u64 = undefined;

    // 1. Small n=24 sanity check with planted mask
    {
        const n = 24;
        buildArray(nums[0..n], 0x123456789ABCDEF0, 1, 1000, 100_000_000);
        const planted_mask: u64 = 0b101100_011010_100101_011001;
        var target: u64 = 0;
        for (0..n) |i| {
            if (((planted_mask >> @intCast(i)) & 1) != 0) target += nums[i];
        }
        const res = hs.solveHorowitzSahni(nums[0..n], target, &buf_a, &buf_b, &scratch);
        if (!res.found_exact or res.best_sum != target) @trap();
        if (!hs.verifyWitness(nums[0..n], res.best_mask, target)) @trap();

        hasher.update(std.mem.asBytes(&res.best_sum));
        hasher.update(std.mem.asBytes(&res.best_mask));
        hasher.update(std.mem.asBytes(&res.steps));
    }

    // 2. Full n=40 exact target match (O(2^20) = 1M per half)
    {
        buildArray(&nums, 0xA1B2C3D4E5F60718, 1, 10_000_000, 50_000_000_000);
        const planted_mask: u64 = 0x9A3C_5E71_2B;
        var target: u64 = 0;
        for (0..40) |i| {
            if (((planted_mask >> @intCast(i)) & 1) != 0) target += nums[i];
        }
        const res = hs.solveHorowitzSahni(&nums, target, &buf_a, &buf_b, &scratch);
        if (!res.found_exact or res.best_sum != target) @trap();
        if (!hs.verifyWitness(&nums, res.best_mask, target)) @trap();

        hasher.update(std.mem.asBytes(&res.best_sum));
        hasher.update(std.mem.asBytes(&res.best_mask));
        hasher.update(std.mem.asBytes(&res.steps));
    }

    // 3. Full n=40 closest-sum scan (all elements multiples of 7, target = 7*K + 3 => full 2^20 two-pointer sweep)
    {
        buildArray(&nums, 0xFEDCBA9876543210, 7, 1_000_000, 10_000_000_000);
        const base_mask: u64 = 0x55AA_33CC_0F;
        var approx: u64 = 0;
        for (0..40) |i| {
            if (((base_mask >> @intCast(i)) & 1) != 0) approx += nums[i];
        }
        const target = approx + 3; // unreachable mod 7, optimal <= target is approx!
        const res = hs.solveHorowitzSahni(&nums, target, &buf_a, &buf_b, &scratch);
        if (res.found_exact or res.best_sum >= target or res.best_sum < approx) @trap();
        if (!hs.verifyWitness(&nums, res.best_mask, res.best_sum)) @trap();

        hasher.update(std.mem.asBytes(&res.best_sum));
        hasher.update(std.mem.asBytes(&res.best_mask));
        hasher.update(std.mem.asBytes(&res.steps));
    }

    return hasher.final();
}
