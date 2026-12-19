module main;

import linalg_base;
import winograd;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private double fabs_d(double v) {
    return v < 0.0 ? -v : v;
}

enum uint MAX_N = 256;
__gshared double[MAX_N * MAX_N] g_a = 0.0;
__gshared double[MAX_N * MAX_N] g_b = 0.0;
__gshared double[MAX_N * MAX_N] g_c = 0.0;
__gshared double[MAX_N * MAX_N] g_ref = 0.0;

private void fill_matrix(double* m, uint n, ref ulong rng) {
    for (uint i = 0; i < n * n; i++) {
        uint bits = cast(uint)(splitmix64(rng) & 0xFFFFU);
        m[i] = (cast(double)bits / 32768.0) - 1.0;
    }
}

private ulong verify_golden(ref ulong rng) {
    const uint[2] sizes = [64, 96];
    ulong h = 14695981039346656037UL;

    for (uint s = 0; s < 2; s++) {
        uint n = sizes[s];
        fill_matrix(g_a.ptr, n, rng);
        fill_matrix(g_b.ptr, n, rng);
        gemm_naive(g_a.ptr, g_b.ptr, g_ref.ptr, n);
        strassen_winograd_gemm(g_a.ptr, n, g_b.ptr, n, g_c.ptr, n, n);

        double max_err = 0.0;
        for (uint i = 0; i < n * n; i++) {
            double err = fabs_d(g_c[i] - g_ref[i]);
            if (err > max_err) max_err = err;
        }
        if (max_err > 1e-10) assert(0);
        h = fnv1a64_u64(h, cast(ulong)cast(long)(g_c[0] * 65536.0));
        h = fnv1a64_u64(h, cast(ulong)cast(long)(g_c[n * n - 1] * 65536.0));
    }
    return h;
}

ulong benchmark() {
    arena_reset();
    ulong rng = 0x8f1bbcdc3c6ef372UL;
    ulong h = verify_golden(rng);

    const uint[3] bench_sizes = [128, 192, 256];
    for (uint k = 0; k < 3; k++) {
        uint n = bench_sizes[k];
        fill_matrix(g_a.ptr, n, rng);
        fill_matrix(g_b.ptr, n, rng);
        strassen_winograd_gemm(g_a.ptr, n, g_b.ptr, n, g_c.ptr, n, n);

        // Spot-check 16 deterministic rows against direct inner product
        for (uint probe = 0; probe < 16; probe++) {
            uint r = (probe * 13 + k * 7) % n;
            uint c = (probe * 29 + k * 11) % n;
            double exact = 0.0;
            for (uint t = 0; t < n; t++) {
                exact += g_a[r * n + t] * g_b[t * n + c];
            }
            if (fabs_d(g_c[r * n + c] - exact) > 1e-9) assert(0);
        }

        const uint stride = (n * n) / 256;
        for (uint idx = 0; idx < n * n; idx += stride) {
            h = fnv1a64_u64(h, cast(ulong)cast(long)(g_c[idx] * 4096.0));
        }
    }

    return h;
}
