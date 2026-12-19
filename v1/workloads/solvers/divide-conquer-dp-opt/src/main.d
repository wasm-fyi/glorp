module main;

import dc_dp;

extern(C) @nogc nothrow:

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private __gshared KMeansWorkspace g_km;
private __gshared PairWindowWorkspace g_pw;

private ulong splitmix64(ulong* st) {
    ulong z = (*st + 0x9e3779b97f4a7c15UL);
    *st = z;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

private void init_kmeans_data(uint n, ulong seed) {
    ulong rng = seed;
    g_km.prefW[0] = 0.0;
    g_km.prefWX[0] = 0.0;
    g_km.prefWX2[0] = 0.0;

    double curX = 0.0;
    for (uint i = 1; i <= n; i++) {
        // Sorted 1D coordinates for optimal contiguous clustering
        double step = 0.25 + cast(double)(splitmix64(&rng) % 50) * 0.1;
        curX += step;
        double w = 1.0 + cast(double)(splitmix64(&rng) % 10);
        g_km.prefW[i] = g_km.prefW[i - 1] + w;
        g_km.prefWX[i] = g_km.prefWX[i - 1] + w * curX;
        g_km.prefWX2[i] = g_km.prefWX2[i - 1] + w * curX * curX;
    }
}

private void init_pair_data(uint n, uint alphabet, ulong seed) {
    ulong rng = seed;
    for (uint i = 1; i <= n; i++) {
        g_pw.arr[i] = cast(uint)(splitmix64(&rng) % alphabet);
    }
}

ulong benchmark() {
    ulong digest = 14695981039346656037UL;

    // 1. Cross-verify K-Means D&C DP against O(k n^2) naive oracle (n = 120, k = 10)
    init_kmeans_data(120, 0x1111222233334444UL);
    double km_dc_small = solve_kmeans_1d_dc(&g_km, 120, 10);
    double km_nv_small = solve_kmeans_1d_naive(&g_km, 120, 10);
    if (fabs_d(km_dc_small - km_nv_small) > 1e-6) {
        return 0xDEAD0001UL;
    }
    digest = fnv_mix(digest, cast(ulong)(km_dc_small * 1000.0 + 0.5));

    // 2. Cross-verify Sliding-Window Pair-Collision D&C DP against O(k n^2) oracle (n = 120, k = 10)
    init_pair_data(120, 24, 0x5555666677778888UL);
    ulong pw_dc_small = solve_pair_partition_dc(&g_pw, 120, 10);
    ulong pw_nv_small = solve_pair_partition_naive(&g_pw, 120, 10);
    if (pw_dc_small != pw_nv_small) {
        return 0xDEAD0002UL;
    }
    digest = fnv_mix(digest, pw_dc_small);

    // 3. Medium/large 1D weighted clustering instances (n = 1024, k = 24 and k = 40)
    init_kmeans_data(1024, 0xAABBCCDDEEFF0011UL);
    double km_1 = solve_kmeans_1d_dc(&g_km, 1024, 24);
    digest = fnv_mix(digest, cast(ulong)(km_1 * 100.0 + 0.5));
    for (uint i = 24; i <= 1024; i += 16) {
        digest = fnv_mix(digest, cast(ulong)g_km.optSplit[i]);
    }

    init_kmeans_data(1280, 0x13572468ACE0BDF1UL);
    double km_2 = solve_kmeans_1d_dc(&g_km, 1280, 40);
    digest = fnv_mix(digest, cast(ulong)(km_2 * 100.0 + 0.5));

    // 4. Sliding-window quadrangle D&C DP (n = 1200, k = 24, alphabet = 64 & 128)
    init_pair_data(1200, 64, 0xFEED1234CAFE5678UL);
    ulong pw_1 = solve_pair_partition_dc(&g_pw, 1200, 24);
    digest = fnv_mix(digest, pw_1);

    init_pair_data(1200, 128, 0x9988776655443322UL);
    ulong pw_2 = solve_pair_partition_dc(&g_pw, 1200, 30);
    digest = fnv_mix(digest, pw_2);

    return digest;
}
