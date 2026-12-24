const V: usize = 64;
const E: usize = 256;
const INF: i32 = 100000000;

var eu: [E]u8 = undefined;
var ev: [E]u8 = undefined;
var ew: [E]i32 = undefined;
var dist: [V]i32 = undefined;
var dist_snap: [V]i32 = undefined;

export fn benchmark() u32 {
    var rng: u32 = 0x718293a4;
    var acc: u32 = 0x811c9dc5;

    for (0..8) |trial| {
        for (0..E) |i| {
            rng = rng *% 1664525 +% 1013904223;
            const u: u8 = @intCast((rng >> 16) % V);
            rng = rng *% 1664525 +% 1013904223;
            const v: u8 = @intCast((rng >> 16) % V);
            rng = rng *% 1664525 +% 1013904223;
            // Signed weights: mostly positive, some negative on forward edges (and occasional neg cycle on odd trials).
            const base: i32 = @as(i32, @intCast((rng >> 16) % 120)) - (if (u < v) @as(i32, 25) else @as(i32, 5));
            eu[i] = u;
            ev[i] = v;
            ew[i] = if ((trial & 1) == 1 and i == 0) -60 else base;
        }

        for (0..V) |i| dist[i] = INF;
        dist[0] = 0;

        // V - 1 Bellman-Ford relaxation rounds with early exit.
        for (0..V - 1) |_| {
            var changed = false;
            for (0..E) |i| {
                const du = dist[eu[i]];
                if (du < INF) {
                    const nd = du + ew[i];
                    if (nd < dist[ev[i]]) {
                        dist[ev[i]] = nd;
                        changed = true;
                    }
                }
            }
            if (!changed) break;
        }

        // Negative-cycle detection pass.
        var neg_cycle: u32 = 0;
        for (0..E) |i| {
            const du = dist[eu[i]];
            if (du < INF and du + ew[i] < dist[ev[i]]) {
                neg_cycle = 1;
                break;
            }
        }

        @memcpy(dist_snap[0..V], dist[0..V]);
        for (0..V) |i| {
            acc = (acc *% 16777619) ^ @as(u32, @bitCast(dist_snap[i]));
        }
        acc ^= neg_cycle *% 2654435761;
    }
    return acc;
}
