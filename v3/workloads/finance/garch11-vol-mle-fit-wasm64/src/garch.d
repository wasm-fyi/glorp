module garch;

import math_stat;

extern(C) @nogc nothrow:

enum int MAX_SERIES = 512;
enum int MAX_DIM = 4;

enum int MODEL_GARCH_NORMAL = 0;
enum int MODEL_GARCH_STUDENT = 1;
enum int MODEL_EGARCH_NORMAL = 2;

struct GarchResult {
    double omega;
    double alpha;
    double beta;
    double gamma;       // leverage parameter (EGARCH only)
    double nu;          // Student-t dof (> 2)
    double logLik;
    double nullLogLik;
    double aic;
    double bic;
    double persistence;
    double uncondVolAnn;
    double forecast1dVol;
    double forecast10dVol;
    double var99;
    int iters;
}

struct GarchWorkspace {
    int n;
    int modelType;
    double sampleVar;
    double[MAX_SERIES] ret;
    double[MAX_SERIES] h; // conditional variance series
}

private void unpackGarchParams(const double* u, double sampleVar, int modelType,
                               double* omega, double* alpha, double* beta, double* gamma, double* nu) {
    if (modelType == MODEL_EGARCH_NORMAL) {
        // u[0]: omega in [-18, -0.1], u[1]: alpha in [0, 1.2], u[2]: beta = 0.99*tanh(u[2]), u[3]: gamma in [-0.8, 0.8]
        *omega = u[0];
        *alpha = 1.2 / (1.0 + safeExp(-u[1]));
        *beta  = 0.992 * tanhD(u[2]);
        *gamma = 0.8 * tanhD(u[3]);
        *nu    = 100.0;
    } else {
        // Softmax transform ensures omega > 0, alpha > 0, beta > 0, alpha + beta < 0.995
        double eu1 = safeExp(u[1] > 12.0 ? 12.0 : (u[1] < -12.0 ? -12.0 : u[1]));
        double eu2 = safeExp(u[2] > 12.0 ? 12.0 : (u[2] < -12.0 ? -12.0 : u[2]));
        double denom = 1.0 + eu1 + eu2;
        *alpha = 0.995 * (eu1 / denom);
        *beta  = 0.995 * (eu2 / denom);
        double logOmega = u[0];
        if (logOmega < -20.0) logOmega = -20.0;
        if (logOmega > -2.0) logOmega = -2.0;
        *omega = safeExp(logOmega) * sampleVar;
        *gamma = 0.0;
        if (modelType == MODEL_GARCH_STUDENT) {
            // nu in (2.2, 42.2)
            *nu = 2.2 + 40.0 / (1.0 + safeExp(-u[3]));
        } else {
            *nu = 100.0;
        }
    }
}

// Negative log-likelihood objective for Nelder-Mead minimization
double garchNegLogLik(GarchWorkspace* ws, const double* u) {
    double omega, alpha, beta, gamma, nu;
    unpackGarchParams(u, ws.sampleVar, ws.modelType, &omega, &alpha, &beta, &gamma, &nu);

    const int n = ws.n;
    if (n < 16) return 1e18;

    double ll = 0.0;
    if (ws.modelType == MODEL_EGARCH_NORMAL) {
        if (llvmFabs(beta) >= 0.995) return 1e18;
        double logVar = safeLog(ws.sampleVar);
        double prevZ = 0.0;
        for (int t = 0; t < n; t++) {
            if (t > 0) {
                logVar = omega + alpha * (llvmFabs(prevZ) - SQRT_2_OVER_PI) + gamma * prevZ + beta * logVar;
                if (logVar < -24.0) logVar = -24.0;
                if (logVar > -1.0) logVar = -1.0;
            }
            double sigma2 = safeExp(logVar);
            double r = ws.ret[t];
            double z = r / llvmSqrt(sigma2);
            ws.h[t] = sigma2;
            ll += -0.5 * (LOG_2PI + logVar + (r * r) / sigma2);
            prevZ = z;
        }
    } else if (ws.modelType == MODEL_GARCH_STUDENT) {
        double pers = alpha + beta;
        double sigma2 = (pers < 0.99) ? (omega / (1.0 - pers)) : ws.sampleVar;
        if (sigma2 < 1e-12) sigma2 = 1e-12;
        double cT = studentTConst(nu);
        double halfNuP1 = 0.5 * (nu + 1.0);
        double nm2 = nu - 2.0;

        for (int t = 0; t < n; t++) {
            if (t > 0) {
                double rPrev = ws.ret[t - 1];
                sigma2 = omega + alpha * (rPrev * rPrev) + beta * sigma2;
                if (sigma2 < 1e-12) sigma2 = 1e-12;
            }
            ws.h[t] = sigma2;
            double r = ws.ret[t];
            ll += cT - 0.5 * safeLog(sigma2) - halfNuP1 * safeLog(1.0 + (r * r) / (nm2 * sigma2));
        }
    } else {
        double pers = alpha + beta;
        double sigma2 = (pers < 0.99) ? (omega / (1.0 - pers)) : ws.sampleVar;
        if (sigma2 < 1e-12) sigma2 = 1e-12;

        for (int t = 0; t < n; t++) {
            if (t > 0) {
                double rPrev = ws.ret[t - 1];
                sigma2 = omega + alpha * (rPrev * rPrev) + beta * sigma2;
                if (sigma2 < 1e-12) sigma2 = 1e-12;
            }
            ws.h[t] = sigma2;
            double r = ws.ret[t];
            ll += -0.5 * (LOG_2PI + safeLog(sigma2) + (r * r) / sigma2);
        }
    }

    if (!(ll > -1e15 && ll < 1e15)) return 1e18;
    return -ll;
}

private void nelderMeadSolve(GarchWorkspace* ws, int dim, const double* initPt, const double* step,
                             int maxIter, double* bestPt, double* bestVal, int* outIters) {
    double[MAX_DIM + 1][MAX_DIM] simplex;
    double[MAX_DIM + 1] fvals;

    for (int d = 0; d < dim; d++) {
        simplex[0][d] = initPt[d];
    }
    fvals[0] = garchNegLogLik(ws, simplex[0].ptr);

    for (int v = 1; v <= dim; v++) {
        for (int d = 0; d < dim; d++) {
            simplex[v][d] = initPt[d];
        }
        simplex[v][v - 1] += step[v - 1];
        fvals[v] = garchNegLogLik(ws, simplex[v].ptr);
    }

    double[MAX_DIM] centroid;
    double[MAX_DIM] xr;
    double[MAX_DIM] xe;
    double[MAX_DIM] xc;

    int iter = 0;
    for (; iter < maxIter; iter++) {
        // Bubble-sort simplex vertices by objective value (dim <= 4 -> max 5 vertices)
        for (int i = 0; i <= dim; i++) {
            for (int j = i + 1; j <= dim; j++) {
                if (fvals[j] < fvals[i]) {
                    double tf = fvals[i];
                    fvals[i] = fvals[j];
                    fvals[j] = tf;
                    for (int d = 0; d < dim; d++) {
                        double td = simplex[i][d];
                        simplex[i][d] = simplex[j][d];
                        simplex[j][d] = td;
                    }
                }
            }
        }

        // Convergence check on function spread & parameter spread
        double fSpread = llvmFabs(fvals[dim] - fvals[0]);
        double xSpread = 0.0;
        for (int d = 0; d < dim; d++) {
            double diff = llvmFabs(simplex[dim][d] - simplex[0][d]);
            if (diff > xSpread) xSpread = diff;
        }
        if (fSpread < 1e-7 && xSpread < 1e-5) break;

        for (int d = 0; d < dim; d++) {
            double s = 0.0;
            for (int i = 0; i < dim; i++) s += simplex[i][d];
            centroid[d] = s / cast(double)dim;
        }

        // Reflection
        for (int d = 0; d < dim; d++) {
            xr[d] = centroid[d] + 1.0 * (centroid[d] - simplex[dim][d]);
        }
        double fr = garchNegLogLik(ws, xr.ptr);

        if (fr >= fvals[0] && fr < fvals[dim - 1]) {
            for (int d = 0; d < dim; d++) simplex[dim][d] = xr[d];
            fvals[dim] = fr;
            continue;
        }

        if (fr < fvals[0]) {
            // Expansion
            for (int d = 0; d < dim; d++) {
                xe[d] = centroid[d] + 2.0 * (xr[d] - centroid[d]);
            }
            double fe = garchNegLogLik(ws, xe.ptr);
            if (fe < fr) {
                for (int d = 0; d < dim; d++) simplex[dim][d] = xe[d];
                fvals[dim] = fe;
            } else {
                for (int d = 0; d < dim; d++) simplex[dim][d] = xr[d];
                fvals[dim] = fr;
            }
            continue;
        }

        // Contraction
        if (fr < fvals[dim]) {
            for (int d = 0; d < dim; d++) {
                xc[d] = centroid[d] + 0.5 * (xr[d] - centroid[d]);
            }
            double fc = garchNegLogLik(ws, xc.ptr);
            if (fc <= fr) {
                for (int d = 0; d < dim; d++) simplex[dim][d] = xc[d];
                fvals[dim] = fc;
                continue;
            }
        } else {
            for (int d = 0; d < dim; d++) {
                xc[d] = centroid[d] + 0.5 * (simplex[dim][d] - centroid[d]);
            }
            double fc = garchNegLogLik(ws, xc.ptr);
            if (fc < fvals[dim]) {
                for (int d = 0; d < dim; d++) simplex[dim][d] = xc[d];
                fvals[dim] = fc;
                continue;
            }
        }

        // Shrink toward best vertex
        for (int i = 1; i <= dim; i++) {
            for (int d = 0; d < dim; d++) {
                simplex[i][d] = simplex[0][d] + 0.5 * (simplex[i][d] - simplex[0][d]);
            }
            fvals[i] = garchNegLogLik(ws, simplex[i].ptr);
        }
    }

    for (int d = 0; d < dim; d++) bestPt[d] = simplex[0][d];
    *bestVal = fvals[0];
    *outIters = iter;
}

GarchResult fitGarchMle(GarchWorkspace* ws, int modelType) {
    ws.modelType = modelType;
    const int n = ws.n;

    double mean = 0.0;
    for (int i = 0; i < n; i++) mean += ws.ret[i];
    mean /= cast(double)n;

    double var = 0.0;
    for (int i = 0; i < n; i++) {
        double d = ws.ret[i] - mean;
        var += d * d;
    }
    var /= cast(double)n;
    if (var < 1e-10) var = 1e-10;
    ws.sampleVar = var;

    // Constant-volatility Gaussian null log-likelihood
    double nullLl = -0.5 * cast(double)n * (LOG_2PI + safeLog(var) + 1.0);

    int dim = (modelType == MODEL_GARCH_NORMAL) ? 3 : 4;

    double[MAX_DIM] bestU;
    double bestNll = 1e18;
    int totalIters = 0;

    // Multi-start Nelder-Mead over two complementary initializations
    for (int start = 0; start < 2; start++) {
        double[MAX_DIM] initPt;
        double[MAX_DIM] step;
        if (modelType == MODEL_EGARCH_NORMAL) {
            double lv = safeLog(var);
            initPt[0] = lv * (start == 0 ? 0.08 : 0.15);
            initPt[1] = start == 0 ? -1.4 : -0.8;
            initPt[2] = start == 0 ? 1.5 : 1.1;
            initPt[3] = start == 0 ? -0.15 : -0.35;
            step[0] = 0.25; step[1] = 0.45; step[2] = 0.35; step[3] = 0.25;
        } else {
            initPt[0] = start == 0 ? -3.2 : -2.3;
            initPt[1] = start == 0 ? -0.5 : 0.2;
            initPt[2] = start == 0 ? 2.1 : 1.3;
            initPt[3] = start == 0 ? -1.2 : 0.5;
            step[0] = 0.6; step[1] = 0.6; step[2] = 0.6; step[3] = 0.8;
        }

        double[MAX_DIM] candU;
        double candNll = 1e18;
        int iters = 0;
        nelderMeadSolve(ws, dim, initPt.ptr, step.ptr, 220, candU.ptr, &candNll, &iters);
        totalIters += iters;
        if (candNll < bestNll) {
            bestNll = candNll;
            for (int d = 0; d < dim; d++) bestU[d] = candU[d];
        }
    }

    // Re-evaluate at optimum to populate ws.h[]
    bestNll = garchNegLogLik(ws, bestU.ptr);
    double ll = -bestNll;

    double omega, alpha, beta, gamma, nu;
    unpackGarchParams(bestU.ptr, ws.sampleVar, modelType, &omega, &alpha, &beta, &gamma, &nu);

    double pers = (modelType == MODEL_EGARCH_NORMAL) ? beta : (alpha + beta);
    double uncondVar = (modelType == MODEL_EGARCH_NORMAL)
        ? safeExp(omega / (1.0 - beta))
        : (omega / (1.0 - pers));
    if (!(uncondVar > 0.0 && uncondVar < 1.0)) uncondVar = ws.sampleVar;

    double rLast = ws.ret[n - 1];
    double hLast = ws.h[n - 1];
    double h1;
    if (modelType == MODEL_EGARCH_NORMAL) {
        double zLast = rLast / llvmSqrt(hLast);
        double logH1 = omega + alpha * (llvmFabs(zLast) - SQRT_2_OVER_PI) + gamma * zLast + beta * safeLog(hLast);
        h1 = safeExp(logH1);
    } else {
        h1 = omega + alpha * (rLast * rLast) + beta * hLast;
    }

    // 10-day ahead average conditional variance forecast
    double hSum = 0.0;
    double hk = h1;
    for (int stepIdx = 0; stepIdx < 10; stepIdx++) {
        hSum += hk;
        if (modelType == MODEL_EGARCH_NORMAL) {
            hk = safeExp(omega + beta * safeLog(hk));
        } else {
            hk = omega + pers * hk;
        }
    }
    double h10Mean = hSum / 10.0;

    double kParam = cast(double)dim;
    double aic = 2.0 * kParam - 2.0 * ll;
    double bic = kParam * safeLog(cast(double)n) - 2.0 * ll;

    // 1-day 99% parametric VaR (Gaussian z=2.3263, Student-t adjusted)
    double z99 = (modelType == MODEL_GARCH_STUDENT)
        ? (2.32634787 + 1.8 / (nu - 1.5))
        : 2.32634787;
    double var99 = z99 * llvmSqrt(h1);

    GarchResult res;
    res.omega = omega;
    res.alpha = alpha;
    res.beta = beta;
    res.gamma = gamma;
    res.nu = nu;
    res.logLik = ll;
    res.nullLogLik = nullLl;
    res.aic = aic;
    res.bic = bic;
    res.persistence = pers;
    res.uncondVolAnn = llvmSqrt(uncondVar * 252.0);
    res.forecast1dVol = llvmSqrt(h1 * 252.0);
    res.forecast10dVol = llvmSqrt(h10Mean * 252.0);
    res.var99 = var99;
    res.iters = totalIters;
    return res;
}
