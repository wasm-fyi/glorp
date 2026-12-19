module main;

import math_stat;
import garch;

extern(C) @nogc nothrow:

private __gshared GarchWorkspace gWs;

private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

// Saturating float->int conversion exercises Wasm 2.0 nontrapping-fptoint
private long quantSat(double x, double scale) {
    double v = x * scale;
    if (v > 9.0e18) v = 9.0e18;
    if (v < -9.0e18) v = -9.0e18;
    return cast(long)v;
}

private void generateGarchSeries(GarchWorkspace* ws, int n, ulong seed,
                                 double omega, double alpha, double beta, double gamma, bool fatTail) {
    ws.n = n;
    ulong rng = seed;
    double h = omega / (1.0 - alpha - beta);
    double prevZ = 0.0;
    for (int t = 0; t < n; t++) {
        double z = stdNormal(&rng);
        if (fatTail) {
            // Chi-square(df=5) scaling for Student-t(nu=5) fat-tailed innovations
            double chi = 0.0;
            for (int k = 0; k < 5; k++) {
                double g = stdNormal(&rng);
                chi += g * g;
            }
            z = z * llvmSqrt(3.0 / chi);
        }
        if (t > 0) {
            double rPrev = ws.ret[t - 1];
            double lev = (rPrev < 0.0) ? gamma : 0.0;
            h = omega + (alpha + lev) * (rPrev * rPrev) + beta * h;
        }
        ws.ret[t] = z * llvmSqrt(h);
        prevZ = z;
    }
}

private bool verifyKat() {
    // 1. GARCH(1,1) recovery on persistent synthetic volatility cluster
    generateGarchSeries(&gWs, 512, 0x13579BDF2468ACE0UL, 0.000018, 0.11, 0.85, 0.0, false);
    GarchResult r1 = fitGarchMle(&gWs, MODEL_GARCH_NORMAL);
    if (r1.logLik <= r1.nullLogLik + 10.0) return false;
    if (r1.persistence < 0.70 || r1.persistence >= 0.996) return false;
    if (r1.alpha < 0.02 || r1.beta < 0.50) return false;

    // 2. Asymmetric leverage series -> EGARCH must recover negative gamma
    generateGarchSeries(&gWs, 512, 0x9876543210FEDCBAUL, 0.000015, 0.04, 0.82, 0.18, false);
    GarchResult r2 = fitGarchMle(&gWs, MODEL_EGARCH_NORMAL);
    if (r2.gamma >= -0.02) return false;
    if (r2.logLik <= r2.nullLogLik + 5.0) return false;

    // 3. Fat-tailed Student-t(nu=5) series -> Student-t GARCH must beat Gaussian GARCH log-likelihood
    generateGarchSeries(&gWs, 512, 0xCAFEBABE12345678UL, 0.000020, 0.09, 0.84, 0.0, true);
    GarchResult rg = fitGarchMle(&gWs, MODEL_GARCH_NORMAL);
    GarchResult rt = fitGarchMle(&gWs, MODEL_GARCH_STUDENT);
    if (rt.logLik <= rg.logLik + 5.0) return false;
    if (rt.nu < 2.3 || rt.nu > 25.0) return false;

    return true;
}

ulong benchmark() {
    if (!verifyKat()) return 0xDEAD0001UL;

    static immutable double[4] omegas = [0.000015, 0.000004, 0.000085, 0.000010];
    static immutable double[4] alphas = [0.12,     0.06,     0.16,     0.08];
    static immutable double[4] betas  = [0.84,     0.91,     0.78,     0.87];
    static immutable double[4] gammas = [0.14,     0.02,     0.08,     0.10];
    static immutable ulong[4]  seeds  = [
        0x243F6A8885A308D3UL,
        0x13198A2E03707344UL,
        0xA4093822299F31D0UL,
        0x082EFA98EC4E6C89UL
    ];

    ulong h = 14695981039346656037UL;

    for (int regime = 0; regime < 4; regime++) {
        bool fat = (regime == 0 || regime == 2);
        generateGarchSeries(&gWs, 512, seeds[regime],
                            omegas[regime], alphas[regime], betas[regime], gammas[regime], fat);

        for (int m = 0; m < 3; m++) {
            GarchResult res = fitGarchMle(&gWs, m);
            h = fnv64(h, cast(ulong)quantSat(res.omega, 1e9));
            h = fnv64(h, cast(ulong)quantSat(res.alpha, 1e6));
            h = fnv64(h, cast(ulong)quantSat(res.beta, 1e6));
            h = fnv64(h, cast(ulong)quantSat(res.gamma, 1e6));
            h = fnv64(h, cast(ulong)quantSat(res.nu, 1e4));
            h = fnv64(h, cast(ulong)quantSat(res.logLik, 1e4));
            h = fnv64(h, cast(ulong)quantSat(res.aic, 1e4));
            h = fnv64(h, cast(ulong)quantSat(res.forecast1dVol, 1e6));
            h = fnv64(h, cast(ulong)quantSat(res.forecast10dVol, 1e6));
            h = fnv64(h, cast(ulong)quantSat(res.var99, 1e6));
        }
    }

    return h;
}
