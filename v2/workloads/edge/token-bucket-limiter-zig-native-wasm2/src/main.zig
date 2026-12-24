// Per-tenant token-bucket rate limiter with burst refills and weighted request admission.

const Bucket = struct {
    tokens: u32,
    capacity: u32,
    refill_rate: u32, // tokens per tick
    last_ts: u32,
};

export fn benchmark() u32 {
    const n_tenants: usize = 64;
    const n_requests: usize = 1024;

    var buckets: [n_tenants]Bucket = undefined;
    var buckets_snap: [n_tenants]Bucket = undefined;

    var rng: u32 = 0x90AB_CDEF;
    for (0..n_tenants) |t| {
        rng = rng *% 1664525 +% 1013904223;
        const cap: u32 = ((rng >> 20) & 127) +% 64;
        const rate: u32 = ((rng >> 14) & 7) +% 2;
        buckets[t] = .{
            .tokens = cap,
            .capacity = cap,
            .refill_rate = rate,
            .last_ts = 0,
        };
    }

    var admitted: u32 = 0;
    var rejected: u32 = 0;
    var now: u32 = 0;

    for (0..n_requests) |req| {
        if (req == n_requests / 2) {
            @memcpy(&buckets_snap, &buckets);
        }
        rng = rng *% 1664525 +% 1013904223;
        now +%= (rng >> 28) & 3;
        const tenant: usize = (rng >> 18) & (n_tenants - 1);
        const cost: u32 = ((rng >> 10) & 31) +% 5;

        var b = &buckets[tenant];
        if (now > b.last_ts) {
            const elapsed = now - b.last_ts;
            const added = elapsed *% b.refill_rate;
            const refilled = b.tokens +% added;
            b.tokens = if (refilled > b.capacity or refilled < b.tokens) b.capacity else refilled;
            b.last_ts = now;
        }

        if (b.tokens >= cost) {
            b.tokens -= cost;
            admitted +%= 1;
        } else {
            rejected +%= 1;
        }
    }

    var digest: u32 = (admitted << 16) ^ rejected;
    for (0..n_tenants) |t| {
        digest ^= buckets[t].tokens +% buckets_snap[t].tokens +% buckets[t].last_ts;
        digest *%= 0x0100_0193;
    }
    return digest;
}
