const std = @import("std");
const cubic = @import("cubic.zig");
const hystart = @import("hystart.zig");

const CubicController = cubic.CubicController;

fn hashF64(h: *std.hash.XxHash64, v: f64) void {
    const q: i64 = @intFromFloat(@round(v * 65536.0));
    h.update(std.mem.asBytes(&q));
}

fn runKnownAnswerTests() bool {
    // 1. RFC 9438 K calculation and W_cubic(K) == W_max
    const k = CubicController.computeK(100.0);
    // cbrt(100 * 0.3 / 0.4) = cbrt(75) ~= 4.2171633265
    if (@abs(k - 4.2171633265) > 1e-6) return false;
    if (@abs(CubicController.wCubic(k, k, 100.0) - 100.0) > 1e-9) return false;
    // Concave for t < K, convex for t > K
    if (!(CubicController.wCubic(k * 0.5, k, 100.0) < 100.0)) return false;
    if (!(CubicController.wCubic(k * 1.5, k, 100.0) > 100.0)) return false;

    // 2. Fast convergence on consecutive lower loss
    var cc = CubicController.init();
    cc.cwnd_segs = 100.0;
    cc.onLoss(1_000_000, false);
    if (@abs(cc.w_max - 100.0) > 1e-6 or @abs(cc.ssthresh_segs - 70.0) > 1e-6) return false;

    cc.cwnd_segs = 80.0; // Lower than w_last_max (100.0)
    cc.onLoss(2_000_000, false);
    // w_max = 80 * (1 + 0.7)/2 = 68.0
    if (@abs(cc.w_max - 68.0) > 1e-6 or cc.fast_conv_events != 1) return false;

    // 3. HyStart++ delay spike entry into CSS -> reversion when delay drops
    var hs = hystart.HyStartState.init(10);
    // Round 1: baseline min RTT = 20_000 us
    for (0..8) |i| {
        hs.onRttSample(20_000 + @as(u64, i) * 100, @as(u64, i) + 1, 20);
    }
    if (hs.phase != .slow_start) return false;
    // Round 2: delay spikes to 32_000 us (>= 20_000 + clamp(2500, 4000, 16000) = 24_000) -> enters CSS
    for (0..8) |i| {
        hs.onRttSample(32_000, 10 + @as(u64, i), 30);
    }
    if (hs.phase != .css or hs.css_entries != 1) return false;
    // Round 3: RTT drops back to 22_000 us (< css_baseline 32_000) -> next round reverts to slow_start
    for (0..8) |i| {
        hs.onRttSample(22_000, 20 + @as(u64, i), 40);
    }
    hs.onRttSample(22_000, 40, 50); // triggers beginRound
    if (hs.phase != .slow_start or hs.css_reversions != 1) return false;

    return true;
}

fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

const LinkProfile = struct {
    base_rtt_us: u64,
    bdp_segs: f64,
    queue_cap_segs: f64,
    random_loss_permille: u64,
    jitter_us: u64,
};

export fn benchmark() u64 {
    if (!runKnownAnswerTests()) {
        return 0xDEAD0001;
    }

    const profiles = [_]LinkProfile{
        // 0: Datacenter low-RTT high-rate link
        .{ .base_rtt_us = 2_000, .bdp_segs = 45.0, .queue_cap_segs = 30.0, .random_loss_permille = 2, .jitter_us = 800 },
        // 1: Cross-country WAN (60ms) with deep buffer (bufferbloat -> HyStart++ trigger)
        .{ .base_rtt_us = 60_000, .bdp_segs = 120.0, .queue_cap_segs = 160.0, .random_loss_permille = 1, .jitter_us = 6_000 },
        // 2: Transatlantic 110ms BDP link with moderate queue & random drops
        .{ .base_rtt_us = 110_000, .bdp_segs = 210.0, .queue_cap_segs = 90.0, .random_loss_permille = 4, .jitter_us = 10_000 },
        // 3: Lossy wireless backhaul with jitter spikes
        .{ .base_rtt_us = 32_000, .bdp_segs = 64.0, .queue_cap_segs = 40.0, .random_loss_permille = 12, .jitter_us = 18_000 },
    };

    var hasher = std.hash.XxHash64.init(0x9438_C0B1_C000_0001);
    var rng: u64 = 0xC0B1C94380123456;

    for (profiles, 0..) |prof, p_idx| {
        var cc = CubicController.init();
        var now_us: u64 = 0;

        for (0..600) |tick| {
            const r = splitMix64(&rng);
            const in_flight = cc.cwnd_segs;
            const queue_segs = @max(0.0, in_flight - prof.bdp_segs);
            const queue_delay_us: u64 = @intFromFloat((queue_segs / @max(1.0, prof.bdp_segs)) * @as(f64, @floatFromInt(prof.base_rtt_us)));

            // Inject transient micro-burst delay every ~90 ticks to exercise HyStart++ CSS
            const burst_us: u64 = if (tick >= 20 and tick <= 35 and p_idx == 1) 12_000 else 0;
            const jitter = r % (prof.jitter_us + 1);
            const rtt_us = prof.base_rtt_us + queue_delay_us + jitter + burst_us;

            now_us += @max(1_000, rtt_us / 6);

            // Tail-drop overflow or stochastic channel loss
            const tail_drop = queue_segs > prof.queue_cap_segs;
            const rand_drop = ((r >> 16) % 1000) < prof.random_loss_permille;
            if (tail_drop or rand_drop) {
                const is_rto = tail_drop and ((r >> 28) % 8 == 0);
                cc.onLoss(now_us, is_rto);
            } else {
                const ack_batch: f64 = @min(4.0, @max(1.0, cc.cwnd_segs / 16.0));
                cc.onAck(ack_batch, rtt_us, now_us);
            }

            if ((tick & 7) == 7) {
                hashF64(&hasher, cc.cwnd_segs);
                hashF64(&hasher, cc.ssthresh_segs);
                hashF64(&hasher, cc.w_max);
                hasher.update(std.mem.asBytes(&@as(u8, @intFromEnum(cc.hs.phase))));
            }
        }

        hashF64(&hasher, cc.cwnd_segs);
        hashF64(&hasher, cc.k_sec);
        hasher.update(std.mem.asBytes(&cc.total_acked_segs));
        hasher.update(std.mem.asBytes(&cc.loss_events));
        hasher.update(std.mem.asBytes(&cc.fast_conv_events));
        hasher.update(std.mem.asBytes(&cc.rto_events));
        hasher.update(std.mem.asBytes(&cc.reno_friendly_ticks));
        hasher.update(std.mem.asBytes(&cc.cubic_concave_ticks));
        hasher.update(std.mem.asBytes(&cc.cubic_convex_ticks));
        hasher.update(std.mem.asBytes(&cc.hs.css_entries));
        hasher.update(std.mem.asBytes(&cc.hs.css_reversions));
    }

    return hasher.final();
}
