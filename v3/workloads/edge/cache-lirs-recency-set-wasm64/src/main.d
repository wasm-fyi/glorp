module main;

import lirs;

@nogc nothrow:

__gshared LirsCache gCache;

pragma(inline, true)
ulong splitmix64(ulong* state) {
    *state += 0x9E3779B97F4A7C15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

uint zipfKey(ulong* rng, uint domain) {
    ulong r0 = splitmix64(rng);
    ulong r1 = splitmix64(rng);
    // Use bit-shifted integer scaling + sign extension operations
    ulong a = r0 & 0xFFFFUL;
    ulong b = r1 & 0xFFFFUL;
    ulong skewed = (a * a * b) >> 32;
    uint idx = cast(uint)((skewed * domain) >> 16);
    if (idx >= domain) idx = domain - 1;
    return 100u + idx;
}

extern (C) ulong benchmark() {
    lirsInit(&gCache);
    ulong rng = 0x123456789ABCDEF0UL;
    ulong h = 14695981039346656037UL;

    // Phase 1: Hot looping working set (420 blocks repeated 6 times)
    ulong p1Hits = 0;
    foreach (_; 0 .. 6) {
        foreach (k; 0 .. 420u) {
            if (lirsAccess(&gCache, 5000u + k)) p1Hits++;
        }
    }
    h = fnv1a64(h, p1Hits);

    // Phase 2: Bursty sequential scan (2,500 one-time blocks interleaved with hot loop touches)
    ulong p2Hits = 0;
    foreach (i; 0 .. 2500u) {
        if (lirsAccess(&gCache, 80000u + i)) p2Hits++;
        if ((i & 7u) == 0u) {
            uint hot = 5000u + ((i >> 3) % 420u);
            if (lirsAccess(&gCache, hot)) p2Hits++;
        }
    }
    h = fnv1a64(h, p2Hits);

    // Phase 3: Re-access the looping working set (LIRS preserves it across scans!)
    ulong p3Hits = 0;
    foreach (_; 0 .. 4) {
        foreach (k; 0 .. 420u) {
            if (lirsAccess(&gCache, 5000u + k)) p3Hits++;
        }
    }
    h = fnv1a64(h, p3Hits);

    // Phase 4: Mixed Zipfian traffic + periodic small scans (6,000 accesses)
    ulong p4Hits = 0;
    foreach (i; 0 .. 6000u) {
        uint key = ((i % 11u) == 0u) ? (200000u + i) : zipfKey(&rng, 2400u);
        if (lirsAccess(&gCache, key)) p4Hits++;
    }

    h = fnv1a64(h, p4Hits);
    h = fnv1a64(h, gCache.accesses);
    h = fnv1a64(h, gCache.hits);
    h = fnv1a64(h, gCache.nonResHits);
    h = fnv1a64(h, gCache.promotions);
    h = fnv1a64(h, gCache.demotions);
    h = fnv1a64(h, gCache.evictions);
    h = fnv1a64(h, cast(ulong)gCache.lirCount);
    h = fnv1a64(h, cast(ulong)gCache.hirResCount);
    h = fnv1a64(h, cast(ulong)gCache.sLen);
    return h;
}
