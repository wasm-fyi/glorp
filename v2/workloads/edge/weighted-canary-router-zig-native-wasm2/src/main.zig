const POOLS: usize = 12;

var weights: [POOLS]u32 = undefined;
var pool_ids: [POOLS]u32 = undefined;
var active_weights: [POOLS]u32 = undefined;
var routed_counts: [POOLS]u32 = undefined;

fn hash2(a: u32, b: u32) u32 {
    var x = a ^ (b *% 0x9e3779b9);
    x ^= x >> 16;
    x *%= 0x85ebca6b;
    x ^= x >> 13;
    x *%= 0xc2b2ae35;
    x ^= x >> 16;
    return x;
}

export fn benchmark() u32 {
    const base_w = [POOLS]u32{ 50, 25, 10, 5, 3, 2, 2, 1, 1, 1, 4, 8 };
    for (0..POOLS) |i| {
        weights[i] = base_w[i];
        pool_ids[i] = @as(u32, @intCast(i + 1)) *% 0x27d4eb2d;
        routed_counts[i] = 0;
    }

    @memcpy(active_weights[0..POOLS], weights[0..POOLS]);

    var acc: u32 = 0x12345678;
    for (0..3072) |req| {
        // Shift canary weights mid-run to simulate progressive rollout.
        if (req == 1536) {
            active_weights[0] = 20;
            active_weights[1] = 40;
            active_weights[2] = 25;
        }
        const req_hash = hash2(@intCast(req), 0xdeadbeef);
        var best_pool: usize = 0;
        var best_score: u64 = 0;

        for (0..POOLS) |p| {
            const h = hash2(req_hash, pool_ids[p]);
            // Deterministic weighted rendezvous score: weight * (1 / (1 - u)) approximated in fixed point.
            const denom: u64 = @as(u64, 0xffffffff - h) + 1;
            const score: u64 = (@as(u64, active_weights[p]) << 32) / denom;
            if (score > best_score) {
                best_score = score;
                best_pool = p;
            }
        }

        routed_counts[best_pool] +%= 1;
        acc = (acc *% 33) ^ (@as(u32, @intCast(best_pool)) +% (req_hash & 0xff));
    }

    var checksum: u32 = acc;
    for (0..POOLS) |p| {
        checksum = (checksum *% 16777619) ^ routed_counts[p];
    }
    return checksum;
}
