module main;

import mack;

extern(C) @nogc nothrow:

private __gshared ActuarialWorkspace gWs;

private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private ulong quantF64(double x) {
    double scaled = x * 1000.0;
    long q = cast(long)(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
    return cast(ulong)q;
}

private bool verifyKat() {
    // Classic 10x10 Mack (1993) ASTIN Bulletin Automatic/General Liability triangle (in thousands)
    static immutable double[10][10] mack1993 = [
        [357848, 1124788, 1735330, 2218270, 2745596, 3319994, 3466336, 3606286, 3833515, 3901463],
        [352118, 1236139, 2170033, 3353322, 3799067, 4120063, 4647867, 4914039, 5339085, 0],
        [290507, 1292306, 2218525, 3235179, 3985995, 4132918, 4628910, 4909315, 0, 0],
        [310608, 1418858, 2195047, 3757447, 4029929, 4381982, 4588268, 0, 0, 0],
        [443160, 1136350, 2128333, 2897821, 3402672, 3873311, 0, 0, 0, 0],
        [396132, 1333217, 2180715, 2985752, 3691712, 0, 0, 0, 0, 0],
        [440832, 1288463, 2419861, 3483130, 0, 0, 0, 0, 0, 0],
        [359480, 1421128, 2864498, 0, 0, 0, 0, 0, 0, 0],
        [376686, 1363294, 0, 0, 0, 0, 0, 0, 0, 0],
        [344014, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    ];

    double[100] flat;
    for (int i = 0; i < 10; i++) {
        for (int j = 0; j < 10; j++) {
            flat[i * 10 + j] = mack1993[i][j];
        }
        gWs.premium[i] = 6500000.0 + cast(double)i * 250000.0;
        gWs.elr[i] = 0.72;
    }

    setCumulativeTriangle(&gWs, flat.ptr, 10);
    ReserveSummary r = runMackAndBF(&gWs, false);

    // Known Mack (1993) ASTIN Bulletin values:
    // Total Chain-Ladder IBNR = 18,680,856; Mack Total Standard Error = 2,447,095
    if (llvmFabs(r.totalClIbnr - 18680856.0) > 250.0) return false;
    if (llvmFabs(r.totalMackSe - 2447095.0) > 500.0) return false;
    if (r.totalBfIbnr <= 0.0 || r.totalGbIbnr <= 0.0) return false;
    return true;
}

export ulong benchmark() {
    if (!verifyKat()) {
        return 0xDEAD0001UL;
    }

    ulong h = 14695981039346656037UL;
    ulong rng = 0xD1B54A32D192ED03UL;

    double[MAX_N * MAX_N] incFlat;

    // Evaluate 32 Property-Casualty reserving triangles across sizes 8..16 and regimes
    for (int line = 0; line < 32; line++) {
        int n = 8 + (line % 9); // 8..16 accident years
        double baseExposure = 100000.0 + cast(double)(line * 27500);
        double trend = 1.02 + 0.015 * cast(double)(line % 5);
        double tailSpeed = 0.52 + 0.04 * cast(double)(line % 4); // reporting/payment speed

        for (int i = 0; i < n; i++) {
            double expYear = baseExposure * llvmExp(cast(double)i * (trend - 1.0));
            double elr = 0.62 + 0.03 * cast(double)((line + i) % 6);
            gWs.premium[i] = expYear;
            gWs.elr[i] = elr;

            double expectedUlt = expYear * elr;
            double remaining = 1.0;
            for (int j = 0; j < n - i; j++) {
                double jitter = 0.85 + 0.30 * (cast(double)(splitmix64(&rng) & 0xFFFFUL) / 65535.0);
                double share = (j == n - 1) ? remaining : remaining * tailSpeed * (1.0 / (1.0 + 0.35 * cast(double)j));
                double inc = expectedUlt * share * jitter;
                incFlat[i * n + j] = inc > 1.0 ? inc : 1.0;
                remaining = remaining > share ? (remaining - share) : 0.02;
            }
        }

        buildCumulativeFromIncremental(&gWs, incFlat.ptr, n);
        ReserveSummary sum = runMackAndBF(&gWs, (line & 1) == 1);

        // Log-normal 95% reserve risk margin (sigma_ln^2 = ln(1 + (SE / IBNR)^2))
        double cv = sum.totalClIbnr > 1.0 ? (sum.totalMackSe / sum.totalClIbnr) : 0.0;
        double sigmaLn = llvmSqrt(llvmLog(1.0 + cv * cv));
        double p95Reserve = sum.totalClIbnr * llvmExp(1.6448536269514722 * sigmaLn - 0.5 * sigmaLn * sigmaLn);

        h = fnv64(h, cast(ulong)sum.ibnrCents);
        h = fnv64(h, cast(ulong)sum.seCents);
        h = fnv64(h, quantF64(sum.totalBfIbnr));
        h = fnv64(h, quantF64(sum.totalGbIbnr));
        h = fnv64(h, quantF64(p95Reserve));
        for (int j = 0; j < n - 1; j++) {
            h = fnv64(h, quantF64(gWs.f[j]));
        }
    }

    return h;
}
