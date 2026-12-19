module mack;

extern(C) @nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double llvmSqrt(double x);

pragma(LDC_intrinsic, "llvm.fabs.f64")
double llvmFabs(double x);

pragma(LDC_intrinsic, "llvm.log.f64")
double llvmLog(double x);

pragma(LDC_intrinsic, "llvm.exp.f64")
double llvmExp(double x);

enum int MAX_N = 16;

struct ReserveSummary {
    double totalClIbnr;
    double totalMackSe;
    double totalBfIbnr;
    double totalGbIbnr;
    long   ibnrCents;
    long   seCents;
}

struct ActuarialWorkspace {
    int n;
    double[MAX_N][MAX_N] cum;
    double[MAX_N] premium;
    double[MAX_N] elr;
    double[MAX_N] f;       // age-to-age development factors f[0..n-2]
    double[MAX_N] cdf;     // cumulative dev factors to ultimate cdf[0..n-1]
    double[MAX_N] sigma2;  // Mack variance parameters sigma^2[0..n-2]
    double[MAX_N] colSum;  // S[k] = sum_{i=0}^{n-2-k} cum[i][k]
    double[MAX_N] ultCl;
    double[MAX_N] ibnrCl;
    double[MAX_N] mseRow;
    double[MAX_N] ibnrBf;
    double[MAX_N] ibnrGb;
}

private double min2(double a, double b) {
    return a < b ? a : b;
}

private double max2(double a, double b) {
    return a > b ? a : b;
}

void buildCumulativeFromIncremental(ActuarialWorkspace* ws, const double* incFlat, int n) {
    ws.n = n;
    for (int i = 0; i < n; i++) {
        double running = 0.0;
        for (int j = 0; j < n - i; j++) {
            running += incFlat[i * n + j];
            ws.cum[i][j] = running;
        }
        for (int j = n - i; j < n; j++) {
            ws.cum[i][j] = 0.0;
        }
    }
}

void setCumulativeTriangle(ActuarialWorkspace* ws, const double* cumFlat, int n) {
    ws.n = n;
    for (int i = 0; i < n; i++) {
        for (int j = 0; j < n; j++) {
            if (j < n - i) {
                ws.cum[i][j] = cumFlat[i * n + j];
            } else {
                ws.cum[i][j] = 0.0;
            }
        }
    }
}

ReserveSummary runMackAndBF(ActuarialWorkspace* ws, bool withTail) {
    const int n = ws.n;
    ReserveSummary res;
    res.totalClIbnr = 0.0;
    res.totalMackSe = 0.0;
    res.totalBfIbnr = 0.0;
    res.totalGbIbnr = 0.0;
    res.ibnrCents = 0;
    res.seCents = 0;

    if (n < 3 || n > MAX_N) {
        return res;
    }

    // 1. Volume-weighted Chain-Ladder age-to-age development factors f[j]
    for (int j = 0; j < n - 1; j++) {
        double num = 0.0;
        double den = 0.0;
        int rows = n - 1 - j;
        for (int i = 0; i < rows; i++) {
            den += ws.cum[i][j];
            num += ws.cum[i][j + 1];
        }
        ws.colSum[j] = den;
        ws.f[j] = den > 1e-12 ? (num / den) : 1.0;
    }

    // Optional exponential decay tail factor beyond development year n-1
    double tailFactor = 1.0;
    if (withTail && n >= 5) {
        double fA = max2(ws.f[n - 3] - 1.0, 1e-5);
        double fB = max2(ws.f[n - 2] - 1.0, 1e-6);
        double decay = min2(0.85, max2(0.15, fB / fA));
        tailFactor = 1.0 + fB * (decay / (1.0 - decay));
    }

    // 2. Cumulative development factors CDF[j] to ultimate
    ws.cdf[n - 1] = tailFactor;
    for (int j = n - 2; j >= 0; j--) {
        ws.cdf[j] = ws.cdf[j + 1] * ws.f[j];
    }

    // 3. Complete the lower triangle with Chain-Ladder projections
    for (int i = 1; i < n; i++) {
        int lastObs = n - 1 - i;
        for (int j = lastObs + 1; j < n; j++) {
            ws.cum[i][j] = ws.cum[i][j - 1] * ws.f[j - 1];
        }
    }

    // 4. Mack (1993) variance parameters sigma^2[j]
    for (int j = 0; j < n - 2; j++) {
        int rows = n - 1 - j;
        double ss = 0.0;
        for (int i = 0; i < rows; i++) {
            double c_ij = ws.cum[i][j];
            if (c_ij > 1e-12) {
                double diff = (ws.cum[i][j + 1] / c_ij) - ws.f[j];
                ss += c_ij * diff * diff;
            }
        }
        ws.sigma2[j] = ss / cast(double)(rows - 1);
    }
    // Mack's extrapolation for sigma^2_{n-2}
    if (n >= 4) {
        double s1 = ws.sigma2[n - 3];
        double s2 = ws.sigma2[n - 4];
        if (s2 > 1e-12) {
            ws.sigma2[n - 2] = min2((s1 * s1) / s2, min2(s1, s2));
        } else {
            ws.sigma2[n - 2] = s1 * 0.5;
        }
    } else {
        ws.sigma2[n - 2] = ws.sigma2[0] * 0.5;
    }

    // 5. Chain-Ladder ultimate, IBNR, Bornhuetter-Ferguson, Benktander, and per-row MSE
    double sumMse = 0.0;
    for (int i = 0; i < n; i++) {
        int diag = n - 1 - i;
        double latest = ws.cum[i][diag];
        double ult = latest * ws.cdf[diag];
        double ibnr = ult - latest;
        ws.ultCl[i] = ult;
        ws.ibnrCl[i] = ibnr;

        double pctUnreported = 1.0 - (1.0 / ws.cdf[diag]);
        double bf = ws.premium[i] * ws.elr[i] * pctUnreported;
        double gb = (latest + bf) * pctUnreported;
        ws.ibnrBf[i] = bf;
        ws.ibnrGb[i] = gb;

        res.totalClIbnr += ibnr;
        res.totalBfIbnr += bf;
        res.totalGbIbnr += gb;

        if (i == 0) {
            ws.mseRow[0] = 0.0;
        } else {
            double acc = 0.0;
            for (int k = diag; k < n - 1; k++) {
                double c_ik = ws.cum[i][k];
                double fk = ws.f[k];
                double sk = ws.colSum[k];
                if (c_ik > 1e-12 && fk > 1e-12 && sk > 1e-12) {
                    acc += (ws.sigma2[k] / (fk * fk)) * ((1.0 / c_ik) + (1.0 / sk));
                }
            }
            // Note: Ult_cl without tail if tail==1.0, otherwise scaled consistently
            double uNoTail = ws.cum[i][n - 1];
            ws.mseRow[i] = uNoTail * uNoTail * acc;
            sumMse += ws.mseRow[i];
        }
    }

    // 6. Total portfolio MSE including cross-year parameter estimation covariance
    double covSum = 0.0;
    for (int i = 1; i < n - 1; i++) {
        double ui = ws.cum[i][n - 1];
        int diagI = n - 1 - i;
        double paramTerm = 0.0;
        for (int k = diagI; k < n - 1; k++) {
            double fk = ws.f[k];
            double sk = ws.colSum[k];
            if (fk > 1e-12 && sk > 1e-12) {
                paramTerm += (ws.sigma2[k] / (fk * fk)) / sk;
            }
        }
        double sumUj = 0.0;
        for (int j = i + 1; j < n; j++) {
            sumUj += ws.cum[j][n - 1];
        }
        covSum += 2.0 * ui * sumUj * paramTerm;
    }

    double totalMse = sumMse + covSum;
    res.totalMackSe = totalMse > 0.0 ? llvmSqrt(totalMse) : 0.0;

    // Nontrapping float-to-int conversions (saturating trunc)
    res.ibnrCents = cast(long)(res.totalClIbnr * 100.0);
    res.seCents = cast(long)(res.totalMackSe * 100.0);
    return res;
}
