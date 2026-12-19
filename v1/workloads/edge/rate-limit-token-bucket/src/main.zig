const std = @import("std");
const tb = @import("token_bucket.zig");

var heap_buf: [512 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnv1a64U64(h_in: u64, v: u64) u64 {
    var h = h_in;
    var s: u6 = 0;
    while (true) {
        h ^= (v >> s) & 0xFF;
        h *%= 1099511628211;
        if (s == 56) break;
        s += 8;
    }
    return h;
}

fn verifyTokenBucketKAT(alloc: std.mem.Allocator) bool {
    var lim = tb.TokenBucketLimiter.init(alloc, 256) catch return false;
    // 1000 tokens/sec (1 token per 1000 us), burst 5
    const pid = lim.addPolicy(1000, 5) orelse return false;
    const key: u64 = 0x1122334455667788;

    // Drain burst of 5 at t = 1_000_000 us
    for (0..5) |i| {
        const d = lim.check(key, pid, 1_000_000, 1);
        if (!d.allowed or d.remaining_tokens != (4 - i)) return false;
    }
    // 6th request denied with retry_after_us
    const d_deny = lim.check(key, pid, 1_000_000, 1);
    if (d_deny.allowed or d_deny.retry_after_us == 0) return false;

    // Halfway refill (+500 us) -> 0.5 tokens, still denied for cost=1, retry_after <= 501 us
    const d_half = lim.check(key, pid, 1_000_500, 1);
    if (d_half.allowed or d_half.frac_q32 == 0) return false;

    // Waiting exact retry_after_us from d_half must allow!
    const d_ok = lim.check(key, pid, 1_000_500 + d_half.retry_after_us, 1);
    if (!d_ok.allowed) return false;

    // Long idle (+10_000_000 us) clamps cleanly to burst=5
    const d_clamp = lim.check(key, pid, 11_001_000, 2);
    if (!d_clamp.allowed or d_clamp.remaining_tokens != 3) return false;

    return true;
}

pub export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    if (!verifyTokenBucketKAT(alloc)) return 0xDEAD0001;

    // Reset FBA for main simulation
    fba.reset();
    var lim = tb.TokenBucketLimiter.init(alloc, 8192) catch return 0xDEAD0002;

    const p0 = lim.addPolicy(25, 6) orelse return 0xDEAD0003;      // 25 req/s, burst 6
    const p1 = lim.addPolicy(250, 20) orelse return 0xDEAD0004;    // 250 req/s, burst 20
    const p2 = lim.addPolicy(2000, 64) orelse return 0xDEAD0005;   // 2000 req/s, burst 64
    const p3 = lim.addPolicy(10_000, 128) orelse return 0xDEAD0006; // 10k req/s, burst 128
    const pols = [4]u32{ p0, p1, p2, p3 };

    var rng: u64 = 0x0123456789abcdef;
    var now_us: u64 = 10_000_000;
    var h: u64 = 14695981039346656037;
    var allowed_total: u64 = 0;
    var denied_total: u64 = 0;

    for (0..20000) |i| {
        const r = splitmix64(&rng);
        const key_id: u64 = if ((r & 3) != 0) ((r >> 8) % 300) else ((r >> 8) % 3600);
        const pol = pols[@intCast((r >> 24) & 3)];
        const cost: u32 = if (((r >> 32) & 15) == 0) 4 else 1;
        now_us += 100 + ((r >> 40) % 900);

        const d = lim.check(key_id, pol, now_us, cost);
        if (d.allowed) {
            allowed_total += 1;
        } else {
            denied_total += 1;
        }
        h = fnv1a64U64(h, if (d.allowed) 1 else 0);
        h = fnv1a64U64(h, d.remaining_tokens);
        h = fnv1a64U64(h, d.frac_q32);
        h = fnv1a64U64(h, d.retry_after_us);
        _ = i;
    }

    h = fnv1a64U64(h, allowed_total);
    h = fnv1a64U64(h, denied_total);
    h = fnv1a64U64(h, lim.live_entries);
    h = fnv1a64U64(h, lim.evictions);
    return h;
}
