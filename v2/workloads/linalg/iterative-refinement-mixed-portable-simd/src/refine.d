module refine;

import types;
import compensated;
import lu_f32;

extern (C) @nogc nothrow:

struct RefineStats {
    double initErr;
    double finalErr;
    double relBackwardErr;
    uint iters;
}

void buildIllConditionedSystem(RefineWorkspace* ws, size_t n, size_t mode, ulong seed) {
    ulong rng = seed;

    // Build moderately ill-conditioned matrix (kappa ~ 1e3..5e4) via graded diagonal + dense coupling
    for (size_t i = 0; i < n; i++) {
        double fi = cast(double)i / cast(double)(n > 1 ? n - 1 : 1);
        double diagScale = (mode == 0)
            ? (1.0 + 180.0 * fi * fi)
            : ((mode == 1) ? (0.5 + 400.0 * fi) : (1.0 + 90.0 * (1.0 - fi)));

        for (size_t j = 0; j < n; j++) {
            double u = randUnit(&rng) - 0.5;
            double dist = glorp_fabs(cast(double)i - cast(double)j);
            double off = (0.35 * u + 0.25 * glorp_sin(0.21 * cast(double)(i + 1) * cast(double)(j + 1))) / (1.0 + 0.45 * dist);
            ws.a64[i * n + j] = off;
        }
        ws.a64[i * n + i] += diagScale * (i % 2 == 0 ? 1.0 : -1.0) + 1.8;
    }

    for (size_t i = 0; i < n; i++) {
        double t = cast(double)i / cast(double)n;
        ws.x_true[i] = glorp_sin(6.283185307179586 * 2.0 * t) + 0.4 * glorp_cos(9.0 * t) + 0.2 * (randUnit(&rng) - 0.5);
    }

    matVecCompensated(ws.a64.ptr, ws.x_true.ptr, ws.b64.ptr, n);
}

double vecInfNorm(const(double)* v, size_t n) {
    double m = 0.0;
    for (size_t i = 0; i < n; i++) {
        double av = glorp_fabs(v[i]);
        if (av > m) m = av;
    }
    return m;
}

double relL2Error(const(double)* x, const(double)* xRef, size_t n) {
    double num = 0.0;
    double den = 0.0;
    for (size_t i = 0; i < n; i++) {
        double d = x[i] - xRef[i];
        num += d * d;
        den += xRef[i] * xRef[i];
    }
    return glorp_sqrt(num) / (den > 1e-24 ? glorp_sqrt(den) : 1.0);
}

double matInfNorm(const(double)* a, size_t n) {
    double maxRow = 0.0;
    for (size_t i = 0; i < n; i++) {
        double s = 0.0;
        const(double)* row = a + i * n;
        for (size_t j = 0; j < n; j++) {
            s += glorp_fabs(row[j]);
        }
        if (s > maxRow) maxRow = s;
    }
    return maxRow;
}

RefineStats runMixedIterativeRefinement(RefineWorkspace* ws, size_t n) {
    RefineStats st;
    st.initErr = 1.0;
    st.finalErr = 1.0;
    st.relBackwardErr = 1.0;
    st.iters = 0;

    if (!factorLuF32(ws.a64.ptr, ws.lu32.ptr, ws.piv.ptr, n)) {
        return st;
    }

    // Initial solve in f32
    for (size_t i = 0; i < n; i++) {
        ws.rhs32[i] = cast(float)ws.b64[i];
    }
    solveLuF32(ws.lu32.ptr, ws.piv.ptr, ws.rhs32.ptr, ws.corr32.ptr, n);
    for (size_t i = 0; i < n; i++) {
        ws.x64[i] = cast(double)ws.corr32[i];
    }

    st.initErr = relL2Error(ws.x64.ptr, ws.x_true.ptr, n);

    double aInf = matInfNorm(ws.a64.ptr, n);
    double bInf = vecInfNorm(ws.b64.ptr, n);

    enum uint MAX_ITERS = 14;
    for (uint iter = 0; iter < MAX_ITERS; iter++) {
        computeResidualCompensated(ws.a64.ptr, ws.x64.ptr, ws.b64.ptr, ws.res64.ptr, n);
        double rInf = vecInfNorm(ws.res64.ptr, n);
        double xInf = vecInfNorm(ws.x64.ptr, n);
        double denom = aInf * xInf + bInf;
        st.relBackwardErr = rInf / (denom > 1e-30 ? denom : 1.0);
        st.iters = iter;

        if (st.relBackwardErr < 1e-14 || rInf == 0.0) {
            break;
        }

        // Normalize residual before casting to f32 to preserve full mantissa range
        double invScale = 1.0 / rInf;
        for (size_t i = 0; i < n; i++) {
            ws.rhs32[i] = cast(float)(ws.res64[i] * invScale);
        }
        solveLuF32(ws.lu32.ptr, ws.piv.ptr, ws.rhs32.ptr, ws.corr32.ptr, n);
        for (size_t i = 0; i < n; i++) {
            ws.x64[i] += rInf * cast(double)ws.corr32[i];
        }
        st.iters = iter + 1;
    }

    st.finalErr = relL2Error(ws.x64.ptr, ws.x_true.ptr, n);
    return st;
}
