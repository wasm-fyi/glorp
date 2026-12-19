module main;

import lmo_hungarian;
import fw_simplex;
import fw_birkhoff;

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

private __gshared SimplexProblem g_sp;
private __gshared SimplexWorkspace g_sw;
private __gshared BirkhoffProblem g_bp;
private __gshared BirkhoffWorkspace g_bw;

private ulong splitmix64(ulong* st) {
    ulong z = (*st + 0x9e3779b97f4a7c15UL);
    *st = z;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private double rand_signed(ulong* st) {
    ulong r = splitmix64(st) >> 11;
    return (cast(double)r * (1.0 / 9007199254740992.0)) * 2.0 - 1.0;
}

private ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong hash_double(ulong h, double v) {
    double scaled = v * 1000000.0;
    long q = cast(long)(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
    return fnv_mix(h, cast(ulong)q);
}

ulong benchmark() {
    ulong digest = 14695981039346656037UL;

    // 1. Away-Step Frank-Wolfe over Probability Simplex (Quadratic Lasso-Simplex, d=96, m=48)
    {
        ulong rng = 0x1020304050607080UL;
        g_sp.m = 48;
        g_sp.d = 96;
        g_sp.radius = 4.0;
        g_sp.l2Reg = 0.05;
        g_sp.logisticMode = false;

        double[MAX_DIM] xStar;
        double sumStar = 0.0;
        for (uint j = 0; j < g_sp.d; j++) {
            xStar[j] = (j % 7 == 0) ? (1.0 + cast(double)(j % 5)) : 0.0;
            sumStar += xStar[j];
        }
        for (uint j = 0; j < g_sp.d; j++) xStar[j] *= (g_sp.radius / sumStar);

        for (uint i = 0; i < g_sp.m; i++) {
            double bi = 0.0;
            for (uint j = 0; j < g_sp.d; j++) {
                double aij = rand_signed(&rng);
                g_sp.A[i * MAX_DIM + j] = aij;
                bi += aij * xStar[j];
            }
            g_sp.b[i] = bi + 0.02 * rand_signed(&rng);
        }

        SimplexResult r = solve_away_step_fw_simplex(&g_sp, &g_sw, 1000, 1e-6);
        if (r.finalObj >= r.initObj || r.finalGap > 1e-4) return 0xDEAD0001UL;
        digest = hash_double(digest, r.finalObj);
        digest = hash_double(digest, r.finalGap);
        digest = fnv_mix(digest, cast(ulong)r.iterations);
        digest = fnv_mix(digest, cast(ulong)r.awaySteps);
        digest = fnv_mix(digest, cast(ulong)r.dropSteps);
        for (uint j = 0; j < g_sp.d; j++) digest = hash_double(digest, g_sw.x[j]);
    }

    // 2. Away-Step Frank-Wolfe over Probability Simplex (Smooth Logistic Loss, d=80, m=64)
    {
        ulong rng = 0xCAFEBABEDEADBEEFUL;
        g_sp.m = 64;
        g_sp.d = 80;
        g_sp.radius = 6.0;
        g_sp.l2Reg = 0.02;
        g_sp.logisticMode = true;

        for (uint i = 0; i < g_sp.m; i++) {
            double y = (i & 1) == 0 ? 1.0 : -1.0;
            g_sp.b[i] = y;
            for (uint j = 0; j < g_sp.d; j++) {
                double bias = (j < 8) ? (0.35 * y) : 0.0;
                g_sp.A[i * MAX_DIM + j] = rand_signed(&rng) + bias;
            }
        }

        SimplexResult r = solve_away_step_fw_simplex(&g_sp, &g_sw, 300, 1e-5);
        if (r.finalObj >= r.initObj) return 0xDEAD0002UL;
        digest = hash_double(digest, r.finalObj);
        digest = hash_double(digest, r.finalGap);
        digest = fnv_mix(digest, cast(ulong)r.iterations);
        digest = fnv_mix(digest, cast(ulong)r.awaySteps);
        for (uint j = 0; j < g_sp.d; j++) digest = hash_double(digest, g_sw.x[j]);
    }

    // 3. Away-Step Frank-Wolfe over Birkhoff Polytope (n = 12 and n = 16, Hungarian LMO)
    uint[2] bNs = [12, 16];
    for (uint t = 0; t < 2; t++) {
        uint n = bNs[t];
        ulong rng = 0x9988776655443322UL ^ (cast(ulong)t * 0x123456789ABCDEF1UL);
        g_bp.n = n;
        g_bp.lambda = 0.25;

        for (uint i = 0; i < n; i++) {
            for (uint j = 0; j < n; j++) {
                g_bp.M[i * n + j] = 0.5 + 0.4 * rand_signed(&rng);
                g_bp.A[i * n + j] = (i == j) ? 0.0 : (0.5 + 0.5 * rand_signed(&rng));
                g_bp.B[i * n + j] = (i == j) ? 0.0 : (0.5 + 0.5 * rand_signed(&rng));
            }
        }

        BirkhoffResult br = solve_away_step_fw_birkhoff(&g_bp, &g_bw, 160, 1e-4);
        if (br.finalObj >= br.initObj || br.rowColMaxErr > 1e-8) {
            return 0xDEAD1000UL + cast(ulong)t;
        }
        digest = hash_double(digest, br.finalObj);
        digest = hash_double(digest, br.finalGap);
        digest = fnv_mix(digest, cast(ulong)br.iterations);
        digest = fnv_mix(digest, cast(ulong)br.awaySteps);
        digest = fnv_mix(digest, cast(ulong)br.dropSteps);
        digest = fnv_mix(digest, cast(ulong)br.activeAtoms);
        for (uint k = 0; k < n * n; k++) digest = hash_double(digest, g_bw.X[k]);
    }

    return digest;
}
