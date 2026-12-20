module main;

import tdigest;
import core.simd : double2;

extern(C) @nogc nothrow:

__gshared TDigest[4] g_shards;
__gshared TDigest g_merged;

private ulong splitmix64(ref ulong state) {
    ulong z = (state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong quantizeF64(double v) {
    // Round to micro-units using saturating float-to-int + sign-ext checksum
    long q = cast(long)(v * 1000.0);
    return cast(ulong)q;
}

// SIMD128 batch weight-sum sanity check over centroid buffer
private double simdSumWeights(const Centroid* c, uint n) {
    double2 acc = [0.0, 0.0];
    uint i = 0;
    for (; i + 1 < n; i += 2) {
        double2 pair = void;
        pair.ptr[0] = c[i].weight;
        pair.ptr[1] = c[i + 1].weight;
        acc = acc + pair;
    }
    double total = acc.array[0] + acc.array[1];
    if (i < n) total += c[i].weight;
    return total;
}

ulong benchmark() {
    ulong rng = 0x123456789ABCDEF0UL;
    ulong h = 14695981039346656037UL;

    for (uint s = 0; s < 4; s++) {
        g_shards[s].reset(100.0);
    }
    g_merged.reset(100.0);

    // Feed 4 distinct skewed telemetry distributions (2500 points each = 10,000 total)
    for (uint i = 0; i < 2500; i++) {
        // Shard 0: heavy-tailed Pareto latency (ms)
        double u0 = cast(double)((splitmix64(rng) >> 11) + 1UL) / cast(double)(1UL << 53);
        double v0 = 2.5 / (u0 * u0 * 0.8 + 0.02);
        g_shards[0].add(v0, 1.0);

        // Shard 1: bimodal cache hit (~1.2ms) + miss (~48ms)
        ulong r1 = splitmix64(rng);
        double u1 = cast(double)(r1 & 0xFFFFUL) / 65535.0;
        double v1 = ((r1 >> 16) % 10 == 0) ? (45.0 + u1 * 30.0) : (0.8 + u1 * 1.4);
        g_shards[1].add(v1, 1.0);

        // Shard 2: log-like bursty payload sizes (KB)
        ulong r2 = splitmix64(rng);
        double u2 = cast(double)(r2 & 0xFFFFFUL) / cast(double)0x100000UL;
        double v2 = 0.5 + (u2 * u2 * u2) * 500.0;
        g_shards[2].add(v2, 1.0);

        // Shard 3: baseline + p99.9 spikes
        ulong r3 = splitmix64(rng);
        double u3 = cast(double)(r3 & 0xFFFFUL) / 65535.0;
        double v3 = (i % 500 == 13) ? (220.0 + u3 * 80.0) : (5.0 + u3 * 12.0);
        g_shards[3].add(v3, 1.0);
    }

    // Monoid merge all 4 shards into g_merged
    for (uint s = 0; s < 4; s++) {
        g_shards[s].compress();
        h = fnv1a64(h, g_shards[s].count);
        h = fnv1a64(h, quantizeF64(simdSumWeights(g_shards[s].centroids.ptr, g_shards[s].count)));
        g_merged.mergeFrom(g_shards[s]);
    }

    immutable double[10] qs = [0.01, 0.05, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99, 0.999, 0.9999];
    double prev = -1.0e300;
    for (uint i = 0; i < 10; i++) {
        double qv = g_merged.quantile(qs[i]);
        // Verify quantile monotonicity
        if (qv < prev) {
            h ^= 0xDEAD0000UL + i;
        }
        prev = qv;
        h = fnv1a64(h, quantizeF64(qv));
    }

    // Query CDF across 16 thresholds
    immutable double[8] xs = [1.0, 2.5, 5.0, 12.0, 25.0, 60.0, 120.0, 250.0];
    for (uint i = 0; i < 8; i++) {
        double c = g_merged.cdf(xs[i]);
        h = fnv1a64(h, quantizeF64(c * 10000.0));
    }

    h = fnv1a64(h, g_merged.count);
    h = fnv1a64(h, quantizeF64(simdSumWeights(g_merged.centroids.ptr, g_merged.count)));
    return h;
}
