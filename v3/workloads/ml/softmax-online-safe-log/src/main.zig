const std = @import("std");
const softmax = @import("softmax.zig");

const VOCAB_SIZE: usize = 32768;

/// 4 MiB static buffer in memory64 linear memory, reset every benchmark() invocation.
var g_arena_buf: [4 * 1024 * 1024]u8 align(16) = undefined;

const SplitMix64 = struct {
    state: u64,

    fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    fn nextU64(self: *SplitMix64) u64 {
        self.state +%= 0x9E37_79B9_7F4A_7C15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
        z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
        return z ^ (z >> 31);
    }

    fn nextRange(self: *SplitMix64, lo: f32, hi: f32) f32 {
        const u: f32 = @as(f32, @floatFromInt(self.nextU64() >> 40)) * (1.0 / 16_777_216.0);
        return lo + (hi - lo) * u;
    }
};

inline fn quantizeF32(v: f32, scale: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    const s = @as(f64, v) * @as(f64, scale);
    const clamped = std.math.clamp(s, -2_000_000_000.0, 2_000_000_000.0);
    return @intFromFloat(@round(clamped));
}

fn fillLogitsRegime(logits: []f32, regime: usize, rng: *SplitMix64) usize {
    var top_idx: usize = 0;
    var top_val: f32 = -std.math.inf(f32);

    for (logits, 0..) |*dst, i| {
        const val: f32 = switch (regime) {
            0 => blk: {
                const base = rng.nextRange(-750.0, 680.0);
                break :blk if (i % 4099 == 137) base + 95.0 else base;
            },
            1 => blk: {
                const r = rng.nextRange(-6.0, 2.5);
                const bump: f32 = if (i == 42 or i == 1337 or i == 19451) 11.5 else if (i % 1024 == 7) 6.2 else 0.0;
                break :blk r + bump - @log(@as(f32, @floatFromInt((i % 256) + 1))) * 0.45;
            },
            2 => rng.nextRange(-0.25, 0.25),
            else => if ((i & 1) == 0) rng.nextRange(40.0, 52.0) else rng.nextRange(-30.0, -18.0),
        };
        dst.* = val;
        if (val > top_val) {
            top_val = val;
            top_idx = i;
        }
    }
    return top_idx;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena_buf);
    const alloc = fba.allocator();

    const logits = alloc.alloc(f32, VOCAB_SIZE) catch return 0;
    const probs_2pass = alloc.alloc(f32, VOCAB_SIZE) catch return 0;
    const probs_online = alloc.alloc(f32, VOCAB_SIZE) catch return 0;
    const log_probs = alloc.alloc(f32, VOCAB_SIZE) catch return 0;

    var rng = SplitMix64.init(0x534F_4654_4D41_5831);
    var hasher = std.crypto.hash.Blake3.init(.{});

    const inv_temps = [_]f32{ 1.0, 1.35, 0.75, 1.0 };

    for (0..4) |regime| {
        const argmax_idx = fillLogitsRegime(logits, regime, &rng);
        const inv_t = inv_temps[regime];

        const st2 = softmax.softmaxTwoPass(logits, probs_2pass, inv_t);
        const st1 = softmax.softmaxOnlineLogSoftmax(logits, probs_online, log_probs, inv_t);

        var max_prob_diff: f32 = 0.0;
        var sum_p1: f64 = 0.0;
        var entropy: f64 = 0.0;

        for (0..VOCAB_SIZE) |i| {
            const p1 = probs_online[i];
            const diff = @abs(p1 - probs_2pass[i]);
            if (diff > max_prob_diff) max_prob_diff = diff;
            sum_p1 += @as(f64, p1);
            if (p1 > 1.0e-12) {
                entropy -= @as(f64, p1) * @as(f64, log_probs[i]);
            }
        }

        const target_a = argmax_idx;
        const target_b = (argmax_idx + 1777) % VOCAB_SIZE;
        const nll_a = -log_probs[target_a];
        const nll_b = -log_probs[target_b];

        var telemetry = [_]i32{
            @intCast(regime),
            @intCast(argmax_idx),
            quantizeF32(st1.max_val, 100.0),
            quantizeF32(st2.max_val, 100.0),
            quantizeF32(st1.denom, 100.0),
            quantizeF32(max_prob_diff, 1_000_000.0),
            quantizeF32(@floatCast(sum_p1), 100_000.0),
            quantizeF32(@floatCast(entropy), 10_000.0),
            quantizeF32(nll_a, 10_000.0),
            quantizeF32(nll_b, 10_000.0),
        };
        hasher.update(std.mem.sliceAsBytes(&telemetry));

        var idx: usize = 0;
        while (idx < VOCAB_SIZE) : (idx += 64) {
            var pair = [_]i32{
                quantizeF32(probs_online[idx], 1_000_000.0),
                quantizeF32(log_probs[idx], 10_000.0),
            };
            hasher.update(std.mem.sliceAsBytes(&pair));
        }
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.mem.readInt(u64, digest[0..8], .little);
}
