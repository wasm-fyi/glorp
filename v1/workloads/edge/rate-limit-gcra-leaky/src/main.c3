module main;

import gcra;

gcra::GcraLimiter g_limiter;

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a64_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn bool verify_gcra_kat() {
    g_limiter.reset();
    // 100 req/s => T = 10ms = 10_000_000 ns, burst = 5
    uint pid = g_limiter.add_policy(10_000_000, 5);
    if (pid != 0) return false;

    ulong key = 0xCAFEBABE12345678;
    // Burst of 5 at t = 1_000_000_000 ns must all succeed
    for (uint i = 0; i < 5; i++) {
        gcra::GcraDecision d = g_limiter.check(key, pid, 1_000_000_000, 1);
        if (!d.allowed || d.remaining != (4 - i)) return false;
    }

    // 6th request at same timestamp must be denied with retry_after = 10ms
    gcra::GcraDecision d6 = g_limiter.check(key, pid, 1_000_000_000, 1);
    if (d6.allowed || d6.retry_after_ns != 10_000_000 || d6.remaining != 0) return false;

    // 1ms before emission (t + 9_999_999 ns) still denied with retry_after = 1 ns
    gcra::GcraDecision d_early = g_limiter.check(key, pid, 1_009_999_999, 1);
    if (d_early.allowed || d_early.retry_after_ns != 1) return false;

    // Exact boundary t + 10_000_000 ns must succeed
    gcra::GcraDecision d_exact = g_limiter.check(key, pid, 1_010_000_000, 1);
    if (!d_exact.allowed || d_exact.remaining != 0) return false;

    // Zero-drift steady spacing: 1000 requests spaced exactly T apart
    ulong t = 1_020_000_000;
    for (uint i = 0; i < 1000; i++) {
        gcra::GcraDecision ds = g_limiter.check(key, pid, t, 1);
        if (!ds.allowed) return false;
        t += 10_000_000;
    }

    // Multi-cost request: after full drain (t + 100ms), cost=3 leaves 2 tokens
    t += 100_000_000;
    gcra::GcraDecision dc = g_limiter.check(key, pid, t, 3);
    if (!dc.allowed || dc.remaining != 2) return false;

    return true;
}

fn ulong benchmark() @export("benchmark") {
    if (!verify_gcra_kat()) {
        return 0xDEAD0001;
    }

    g_limiter.reset();
    // Policy 0: Free tier - 10 req/s (T=100ms), burst 5
    uint p_free = g_limiter.add_policy(100_000_000, 5);
    // Policy 1: Pro tier - 100 req/s (T=10ms), burst 20
    uint p_pro = g_limiter.add_policy(10_000_000, 20);
    // Policy 2: Enterprise - 1000 req/s (T=1ms), burst 100
    uint p_ent = g_limiter.add_policy(1_000_000, 100);
    // Policy 3: Heavy write - 20 req/s (T=50ms), burst 8
    uint p_write = g_limiter.add_policy(50_000_000, 8);

    uint[4] pols = { p_free, p_pro, p_ent, p_write };

    ulong rng = 0x243f6a8885a308d3;
    ulong now_ns = 1_000_000_000_000;
    ulong h = 14695981039346656037;
    ulong total_allowed = 0;
    ulong total_denied = 0;

    for (uint i = 0; i < 16000; i++) {
        ulong r = splitmix64(&rng);
        // Mix hot keys (first 256) and long-tail keys (up to 3500)
        ulong key_id = (r & 3) != 0 ? (r >> 8) % 256 : (r >> 8) % 3500;
        uint pol = pols[(uint)((r >> 24) & 3)];
        uint cost = ((r >> 32) & 15) == 0 ? 3 : 1;

        now_ns += 50_000 + ((r >> 40) % 450_000);

        gcra::GcraDecision d = g_limiter.check(key_id, pol, now_ns, cost);
        if (d.allowed) {
            total_allowed++;
        } else {
            total_denied++;
        }

        h = fnv1a64_u64(h, d.allowed ? 1 : 0);
        h = fnv1a64_u64(h, (ulong)d.remaining);
        h = fnv1a64_u64(h, d.retry_after_ns);
        h = fnv1a64_u64(h, d.tat_ns);

        if ((i & 2047) == 2047) {
            uint swept = g_limiter.sweep_expired(now_ns);
            h = fnv1a64_u64(h, (ulong)swept);
        }
    }

    h = fnv1a64_u64(h, total_allowed);
    h = fnv1a64_u64(h, total_denied);
    h = fnv1a64_u64(h, (ulong)g_limiter.live_entries);
    h = fnv1a64_u64(h, (ulong)g_limiter.evictions);
    return h;
}
