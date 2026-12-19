module fw_simplex;

extern(C) @nogc nothrow:

enum uint MAX_DIM = 128;
enum uint MAX_ROWS = 64;

struct SimplexProblem {
    uint m;
    uint d;
    double radius;
    double l2Reg;
    bool logisticMode;
    double[MAX_ROWS * MAX_DIM] A;
    double[MAX_ROWS] b;
}

struct SimplexWorkspace {
    double[MAX_DIM] x;
    double[MAX_DIM] grad;
    double[MAX_DIM] dir;
    double[MAX_DIM] alpha;       // barycentric weight of each coordinate atom e_i * R
    double[MAX_ROWS] Ax;
    double[MAX_ROWS] Ad;
}

struct SimplexResult {
    double finalObj;
    double initObj;
    double finalGap;
    uint iterations;
    uint awaySteps;
    uint dropSteps;
    uint activeAtoms;
}

private double det_exp(double x) {
    if (x > 700.0) return 1e300;
    if (x < -700.0) return 0.0;
    enum double LN2 = 0.693147180559945309417232121458;
    double kd = x / LN2;
    int k = cast(int)(kd >= 0.0 ? kd + 0.5 : kd - 0.5);
    double r = x - cast(double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 15; i++) {
        term *= r / cast(double)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0; k--; }
    while (k < 0) { sum *= 0.5; k++; }
    return sum;
}

private double det_log1p_exp(double t) {
    // Stable log(1 + exp(t))
    if (t > 30.0) return t;
    if (t < -30.0) return det_exp(t);
    double e = det_exp(t);
    double z = 1.0 + e;
    // log(z) via frexp-style scaling
    int ex = 0;
    while (z >= 1.4142135623730951) { z *= 0.5; ex++; }
    while (z < 0.7071067811865476) { z *= 2.0; ex--; }
    double u = (z - 1.0) / (z + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = u;
    for (int k = 1; k <= 12; k++) {
        term *= u2;
        sum += term / cast(double)(2 * k + 1);
    }
    enum double LN2 = 0.693147180559945309417232121458;
    return 2.0 * sum + cast(double)ex * LN2;
}

private double eval_obj_and_grad(
    const SimplexProblem* prob,
    SimplexWorkspace* ws,
    bool computeGrad
) {
    uint m = prob.m;
    uint d = prob.d;
    for (uint i = 0; i < m; i++) {
        double s = 0.0;
        const double* row = &prob.A[i * MAX_DIM];
        for (uint j = 0; j < d; j++) s += row[j] * ws.x[j];
        ws.Ax[i] = s;
    }

    double obj = 0.0;
    if (computeGrad) {
        for (uint j = 0; j < d; j++) ws.grad[j] = prob.l2Reg * ws.x[j];
    }
    for (uint j = 0; j < d; j++) {
        obj += 0.5 * prob.l2Reg * ws.x[j] * ws.x[j];
    }

    if (!prob.logisticMode) {
        double invM = 1.0 / cast(double)m;
        for (uint i = 0; i < m; i++) {
            double r = ws.Ax[i] - prob.b[i];
            obj += 0.5 * invM * r * r;
            if (computeGrad) {
                double g = invM * r;
                const double* row = &prob.A[i * MAX_DIM];
                for (uint j = 0; j < d; j++) ws.grad[j] += g * row[j];
            }
        }
    } else {
        double invM = 1.0 / cast(double)m;
        for (uint i = 0; i < m; i++) {
            double yi = prob.b[i]; // +-1
            double margin = -yi * ws.Ax[i];
            obj += invM * det_log1p_exp(margin);
            if (computeGrad) {
                // sigmoid(margin) = 1 / (1 + exp(-margin))
                double sig;
                if (margin >= 0.0) {
                    sig = 1.0 / (1.0 + det_exp(-margin));
                } else {
                    double em = det_exp(margin);
                    sig = em / (1.0 + em);
                }
                double g = invM * (-yi * sig);
                const double* row = &prob.A[i * MAX_DIM];
                for (uint j = 0; j < d; j++) ws.grad[j] += g * row[j];
            }
        }
    }
    return obj;
}

SimplexResult solve_away_step_fw_simplex(
    const SimplexProblem* prob,
    SimplexWorkspace* ws,
    uint maxIters,
    double tolGap
) {
    uint m = prob.m;
    uint d = prob.d;
    double R = prob.radius;

    // Start at vertex 0: x = R * e_0, alpha = [1, 0, ...]
    for (uint j = 0; j < d; j++) {
        ws.x[j] = (j == 0) ? R : 0.0;
        ws.alpha[j] = (j == 0) ? 1.0 : 0.0;
    }

    SimplexResult res;
    res.initObj = eval_obj_and_grad(prob, ws, true);
    res.finalObj = res.initObj;
    res.finalGap = 1e30;
    res.iterations = 0;
    res.awaySteps = 0;
    res.dropSteps = 0;
    res.activeAtoms = 1;

    double lipschitz = 4.0;

    for (uint it = 0; it < maxIters; it++) {
        double curObj = eval_obj_and_grad(prob, ws, true);
        res.finalObj = curObj;

        // LMO: s = R * e_{sIdx} minimizing <grad, s>
        uint sIdx = 0;
        double minG = ws.grad[0];
        for (uint j = 1; j < d; j++) {
            if (ws.grad[j] < minG) {
                minG = ws.grad[j];
                sIdx = j;
            }
        }

        // Away oracle: a = R * e_{aIdx} maximizing <grad, a> over active atoms (alpha[j] > 1e-12)
        uint aIdx = 0;
        double maxG = -1e300;
        for (uint j = 0; j < d; j++) {
            if (ws.alpha[j] > 1e-12 && ws.grad[j] > maxG) {
                maxG = ws.grad[j];
                aIdx = j;
            }
        }

        double dotGX = 0.0;
        for (uint j = 0; j < d; j++) dotGX += ws.grad[j] * ws.x[j];

        double gapFW = dotGX - R * minG;  // <grad, x - s> >= 0
        double gapAway = R * maxG - dotGX; // <grad, a - x> >= 0
        res.finalGap = gapFW;
        if (gapFW <= tolGap) {
            res.iterations = it;
            break;
        }

        bool useFW = (gapFW >= gapAway);
        double gammaMax;
        double gapDir;
        if (useFW) {
            for (uint j = 0; j < d; j++) {
                ws.dir[j] = ((j == sIdx) ? R : 0.0) - ws.x[j];
            }
            gammaMax = 1.0;
            gapDir = gapFW;
        } else {
            for (uint j = 0; j < d; j++) {
                ws.dir[j] = ws.x[j] - ((j == aIdx) ? R : 0.0);
            }
            double aa = ws.alpha[aIdx];
            gammaMax = (aa >= 1.0 - 1e-14) ? 1.0 : (aa / (1.0 - aa));
            gapDir = gapAway;
            res.awaySteps++;
        }

        double dirNorm2 = 0.0;
        for (uint j = 0; j < d; j++) dirNorm2 += ws.dir[j] * ws.dir[j];

        double gamma = 0.0;
        if (!prob.logisticMode) {
            // Exact analytical line search for quadratic objective
            double denom = prob.l2Reg * dirNorm2;
            double invM = 1.0 / cast(double)m;
            for (uint i = 0; i < m; i++) {
                double ad = 0.0;
                const double* row = &prob.A[i * MAX_DIM];
                for (uint j = 0; j < d; j++) ad += row[j] * ws.dir[j];
                denom += invM * ad * ad;
            }
            gamma = (denom > 1e-18) ? (gapDir / denom) : gammaMax;
            if (gamma > gammaMax) gamma = gammaMax;
            if (gamma < 0.0) gamma = 0.0;
        } else {
            // Adaptive Pedregosa backtracking line search for smooth logistic loss
            double L = lipschitz * 0.8;
            if (L < 1e-4) L = 1e-4;
            double g = 0.0;
            for (uint bt = 0; bt < 20; bt++) {
                g = (dirNorm2 > 1e-18) ? (gapDir / (L * dirNorm2)) : gammaMax;
                if (g > gammaMax) g = gammaMax;
                // Temporarily step x_next = x + g * dir
                for (uint j = 0; j < d; j++) ws.x[j] += g * ws.dir[j];
                double nextObj = eval_obj_and_grad(prob, ws, false);
                for (uint j = 0; j < d; j++) ws.x[j] -= g * ws.dir[j];
                double rhs = curObj - g * gapDir + 0.5 * L * g * g * dirNorm2;
                if (nextObj <= rhs + 1e-12) break;
                L *= 2.0;
            }
            lipschitz = L;
            gamma = g;
        }

        // Update active weights and x = R * alpha
        if (useFW) {
            double scale = 1.0 - gamma;
            for (uint j = 0; j < d; j++) {
                ws.alpha[j] *= scale;
            }
            ws.alpha[sIdx] += gamma;
        } else {
            double scale = 1.0 + gamma;
            for (uint j = 0; j < d; j++) {
                ws.alpha[j] *= scale;
            }
            ws.alpha[aIdx] -= gamma;
            if (ws.alpha[aIdx] <= 1e-13) {
                ws.alpha[aIdx] = 0.0;
                res.dropSteps++;
            }
        }

        double sumA = 0.0;
        for (uint j = 0; j < d; j++) {
            if (ws.alpha[j] < 0.0) ws.alpha[j] = 0.0;
            sumA += ws.alpha[j];
        }
        double invSum = (sumA > 0.0) ? (1.0 / sumA) : 1.0;
        uint act = 0;
        for (uint j = 0; j < d; j++) {
            ws.alpha[j] *= invSum;
            ws.x[j] = R * ws.alpha[j];
            if (ws.alpha[j] > 1e-12) act++;
        }
        res.activeAtoms = act;
        res.iterations = it + 1;
    }

    res.finalObj = eval_obj_and_grad(prob, ws, true);
    return res;
}
