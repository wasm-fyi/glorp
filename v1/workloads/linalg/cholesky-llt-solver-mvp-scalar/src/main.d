module main;

import cholesky;
import ldc.intrinsics : llvm_sqrt;

@nogc nothrow:

align(16) __gshared double[PACKED_LEN] g_A = void;
align(16) __gshared double[PACKED_LEN] g_L = void;
align(16) __gshared double[MAT_N] g_b = void;
align(16) __gshared double[MAT_N] g_x = void;
align(16) __gshared double[MAT_N * 16] g_factors = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

void buildExpCorrelation(double* A, double length_scale, double nugget) {
    for (size_t i = 0; i < MAT_N; ++i) {
        for (size_t j = 0; j <= i; ++j) {
            double d = cast(double)(i - j);
            double v = expPure(-d / length_scale);
            if (i == j) v += nugget;
            A[packedIdx(i, j)] = v;
        }
    }
}

void buildGaussianCorrelation(double* A, double length_scale, double nugget) {
    for (size_t i = 0; i < MAT_N; ++i) {
        for (size_t j = 0; j <= i; ++j) {
            double d = cast(double)(i - j) / length_scale;
            double v = expPure(-(d * d));
            if (i == j) v += nugget;
            A[packedIdx(i, j)] = v;
        }
    }
}

void buildFactorCorrelation(double* A, double nugget) {
    enum size_t K = 16;
    ulong rng = 0x517CC1B727220A95UL;
    for (size_t i = 0; i < MAT_N; ++i) {
        for (size_t f = 0; f < K; ++f) {
            rng += 0x9E3779B97F4A7C15UL;
            ulong z = rng;
            z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
            z ^= z >> 31;
            double u = cast(double)(cast(uint)(z >> 40)) / 16777216.0 - 0.5;
            g_factors[i * K + f] = u;
        }
    }
    double[MAT_N] inv_sd = void;
    for (size_t i = 0; i < MAT_N; ++i) {
        double s = dotSimd(&g_factors[i * K], &g_factors[i * K], K) + nugget;
        inv_sd[i] = 1.0 / llvm_sqrt(s);
    }
    for (size_t i = 0; i < MAT_N; ++i) {
        for (size_t j = 0; j <= i; ++j) {
            double cov = dotSimd(&g_factors[i * K], &g_factors[j * K], K);
            if (i == j) cov += nugget;
            A[packedIdx(i, j)] = (i == j) ? 1.0 : (cov * inv_sd[i] * inv_sd[j]);
        }
    }
}

ulong runSolveSuite(ulong h) {
    for (size_t i = 0; i < PACKED_LEN; ++i) {
        g_L[i] = g_A[i];
    }
    if (!choleskyFactorPacked(g_L.ptr, MAT_N)) {
        return 0xDEAD0001UL;
    }

    double logdet = computeLogDet(g_L.ptr, MAT_N);
    long q_ld = cast(long)(logdet * 1e6);
    h = fnv1a64(h, cast(ulong)q_ld);

    for (size_t rhs = 0; rhs < NUM_RHS; ++rhs) {
        for (size_t i = 0; i < MAT_N; ++i) {
            double angle = cast(double)(i + 1) * 0.17 * cast(double)(rhs + 1);
            // Smooth oscillating deterministic RHS
            int s = cast(int)((i * 7 + rhs * 13) & 31) - 16;
            g_b[i] = cast(double)s * 0.0625 + (angle * 0.01);
        }
        choleskySolvePacked(g_L.ptr, MAT_N, g_b.ptr, g_x.ptr);
        double rel_err = verifyResidualPacked(g_A.ptr, MAT_N, g_x.ptr, g_b.ptr);
        if (!(rel_err < 1e-9)) {
            return 0xDEAD0002UL;
        }
        for (size_t i = 0; i < MAT_N; ++i) {
            double qv = g_x[i] * 1e6;
            if (qv > 1e12) qv = 1e12;
            if (qv < -1e12) qv = -1e12;
            h = fnv1a64(h, cast(ulong)cast(long)qv);
        }
    }
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    buildExpCorrelation(g_A.ptr, 12.0, 0.02);
    h = runSolveSuite(h);
    if (h == 0xDEAD0001UL || h == 0xDEAD0002UL) return h;

    buildGaussianCorrelation(g_A.ptr, 9.0, 0.05);
    h = runSolveSuite(h);
    if (h == 0xDEAD0001UL || h == 0xDEAD0002UL) return h;

    buildFactorCorrelation(g_A.ptr, 0.15);
    h = runSolveSuite(h);

    return h;
}
