module fw_birkhoff;

import lmo_hungarian;

extern(C) @nogc nothrow:

enum uint MAX_ATOMS = 192;

struct BirkhoffProblem {
    uint n;
    double lambda;
    double[MAX_BN * MAX_BN] M; // target matrix
    double[MAX_BN * MAX_BN] A; // graph adjacency A
    double[MAX_BN * MAX_BN] B; // graph adjacency B
}

struct BirkhoffWorkspace {
    double[MAX_BN * MAX_BN] X;
    double[MAX_BN * MAX_BN] G;
    double[MAX_BN * MAX_BN] D;
    double[MAX_BN * MAX_BN] AXmXB;
    double[MAX_BN * MAX_BN] ADmDB;
    double[MAX_BN * MAX_BN] tmp;

    ubyte[MAX_ATOMS * MAX_BN] atomPerms;
    double[MAX_ATOMS] atomAlpha;
    uint numAtoms;

    ubyte[MAX_BN] fwPerm;
    HungarianScratch hung;
}

struct BirkhoffResult {
    double initObj;
    double finalObj;
    double finalGap;
    double rowColMaxErr;
    uint iterations;
    uint awaySteps;
    uint dropSteps;
    uint activeAtoms;
}

private double fabs_d(double x) {
    return x < 0.0 ? -x : x;
}

// f(X) = 0.5 * ||X - M||_F^2 + 0.5 * lambda * ||A X - X B||_F^2
// grad(X) = (X - M) + lambda * (A^T R - R B^T), where R = A X - X B
private double eval_birkhoff(const BirkhoffProblem* prob, BirkhoffWorkspace* ws) {
    uint n = prob.n;
    uint nn = n * n;
    double obj = 0.0;

    for (uint k = 0; k < nn; k++) {
        double diff = ws.X[k] - prob.M[k];
        obj += 0.5 * diff * diff;
        ws.G[k] = diff;
    }

    // AXmXB = A * X - X * B
    for (uint i = 0; i < n; i++) {
        for (uint j = 0; j < n; j++) {
            double ax = 0.0;
            double xb = 0.0;
            for (uint t = 0; t < n; t++) {
                ax += prob.A[i * n + t] * ws.X[t * n + j];
                xb += ws.X[i * n + t] * prob.B[t * n + j];
            }
            double r = ax - xb;
            ws.AXmXB[i * n + j] = r;
            obj += 0.5 * prob.lambda * r * r;
        }
    }

    // Add lambda * (A^T * R - R * B^T) to G
    for (uint i = 0; i < n; i++) {
        for (uint j = 0; j < n; j++) {
            double atr = 0.0;
            double rbt = 0.0;
            for (uint t = 0; t < n; t++) {
                atr += prob.A[t * n + i] * ws.AXmXB[t * n + j];
                rbt += ws.AXmXB[i * n + t] * prob.B[j * n + t];
            }
            ws.G[i * n + j] += prob.lambda * (atr - rbt);
        }
    }
    return obj;
}

private int find_atom(const BirkhoffWorkspace* ws, const ubyte* perm, uint n) {
    for (uint a = 0; a < ws.numAtoms; a++) {
        const ubyte* ap = &ws.atomPerms[a * MAX_BN];
        bool same = true;
        for (uint i = 0; i < n; i++) {
            if (ap[i] != perm[i]) { same = false; break; }
        }
        if (same) return cast(int)a;
    }
    return -1;
}

private void rebuild_x_from_atoms(BirkhoffWorkspace* ws, uint n) {
    uint nn = n * n;
    for (uint k = 0; k < nn; k++) ws.X[k] = 0.0;
    double sumA = 0.0;
    for (uint a = 0; a < ws.numAtoms; a++) sumA += ws.atomAlpha[a];
    double inv = (sumA > 0.0) ? (1.0 / sumA) : 1.0;
    for (uint a = 0; a < ws.numAtoms; a++) {
        double w = ws.atomAlpha[a] * inv;
        ws.atomAlpha[a] = w;
        const ubyte* ap = &ws.atomPerms[a * MAX_BN];
        for (uint i = 0; i < n; i++) {
            ws.X[i * n + ap[i]] += w;
        }
    }
}

BirkhoffResult solve_away_step_fw_birkhoff(
    const BirkhoffProblem* prob,
    BirkhoffWorkspace* ws,
    uint maxIters,
    double tolGap
) {
    uint n = prob.n;
    uint nn = n * n;

    // Initialize at identity permutation vertex
    ws.numAtoms = 1;
    ws.atomAlpha[0] = 1.0;
    for (uint i = 0; i < n; i++) ws.atomPerms[i] = cast(ubyte)i;
    rebuild_x_from_atoms(ws, n);

    BirkhoffResult res;
    res.initObj = eval_birkhoff(prob, ws);
    res.finalObj = res.initObj;
    res.finalGap = 1e30;
    res.rowColMaxErr = 0.0;
    res.iterations = 0;
    res.awaySteps = 0;
    res.dropSteps = 0;
    res.activeAtoms = 1;

    for (uint it = 0; it < maxIters; it++) {
        res.finalObj = eval_birkhoff(prob, ws);

        // LMO via exact Hungarian assignment on gradient matrix G
        hungarian_min_assignment(&ws.G[0], n, &ws.fwPerm[0], &ws.hung);

        double dotGX = 0.0;
        for (uint k = 0; k < nn; k++) dotGX += ws.G[k] * ws.X[k];

        double dotGS = 0.0;
        for (uint i = 0; i < n; i++) dotGS += ws.G[i * n + ws.fwPerm[i]];

        // Away oracle over active permutation atoms
        uint awayIdx = 0;
        double maxGA = -1e300;
        for (uint a = 0; a < ws.numAtoms; a++) {
            const ubyte* ap = &ws.atomPerms[a * MAX_BN];
            double dot = 0.0;
            for (uint i = 0; i < n; i++) dot += ws.G[i * n + ap[i]];
            if (dot > maxGA) {
                maxGA = dot;
                awayIdx = a;
            }
        }

        double gapFW = dotGX - dotGS;
        double gapAway = maxGA - dotGX;
        res.finalGap = gapFW;
        if (gapFW <= tolGap) {
            res.iterations = it;
            break;
        }

        bool useFW = (gapFW >= gapAway) || (ws.numAtoms <= 1);
        double gammaMax;
        double gapDir;
        if (useFW) {
            for (uint k = 0; k < nn; k++) ws.D[k] = -ws.X[k];
            for (uint i = 0; i < n; i++) ws.D[i * n + ws.fwPerm[i]] += 1.0;
            gammaMax = 1.0;
            gapDir = gapFW;
        } else {
            for (uint k = 0; k < nn; k++) ws.D[k] = ws.X[k];
            const ubyte* ap = &ws.atomPerms[awayIdx * MAX_BN];
            for (uint i = 0; i < n; i++) ws.D[i * n + ap[i]] -= 1.0;
            double aa = ws.atomAlpha[awayIdx];
            gammaMax = (aa >= 1.0 - 1e-14) ? 1.0 : (aa / (1.0 - aa));
            gapDir = gapAway;
            res.awaySteps++;
        }

        // Exact quadratic line search along D: denom = ||D||_F^2 + lambda * ||A D - D B||_F^2
        double dNorm2 = 0.0;
        for (uint k = 0; k < nn; k++) dNorm2 += ws.D[k] * ws.D[k];

        double lin2 = 0.0;
        for (uint i = 0; i < n; i++) {
            for (uint j = 0; j < n; j++) {
                double ad = 0.0;
                double db = 0.0;
                for (uint t = 0; t < n; t++) {
                    ad += prob.A[i * n + t] * ws.D[t * n + j];
                    db += ws.D[i * n + t] * prob.B[t * n + j];
                }
                double diff = ad - db;
                lin2 += diff * diff;
            }
        }
        double denom = dNorm2 + prob.lambda * lin2;
        double gamma = (denom > 1e-18) ? (gapDir / denom) : gammaMax;
        if (gamma > gammaMax) gamma = gammaMax;
        if (gamma < 0.0) gamma = 0.0;

        if (useFW) {
            double scale = 1.0 - gamma;
            for (uint a = 0; a < ws.numAtoms; a++) ws.atomAlpha[a] *= scale;
            int found = find_atom(ws, &ws.fwPerm[0], n);
            if (found >= 0) {
                ws.atomAlpha[found] += gamma;
            } else if (ws.numAtoms < MAX_ATOMS) {
                uint idx = ws.numAtoms++;
                for (uint i = 0; i < n; i++) ws.atomPerms[idx * MAX_BN + i] = ws.fwPerm[i];
                ws.atomAlpha[idx] = gamma;
            } else {
                // Replace smallest-weight atom if pool is saturated
                uint minA = 0;
                for (uint a = 1; a < ws.numAtoms; a++) {
                    if (ws.atomAlpha[a] < ws.atomAlpha[minA]) minA = a;
                }
                for (uint i = 0; i < n; i++) ws.atomPerms[minA * MAX_BN + i] = ws.fwPerm[i];
                ws.atomAlpha[minA] += gamma;
            }
        } else {
            double scale = 1.0 + gamma;
            for (uint a = 0; a < ws.numAtoms; a++) ws.atomAlpha[a] *= scale;
            ws.atomAlpha[awayIdx] -= gamma;
            if (ws.atomAlpha[awayIdx] <= 1e-12) {
                // Drop atom by swapping with last active atom
                uint last = ws.numAtoms - 1;
                if (awayIdx != last) {
                    ws.atomAlpha[awayIdx] = ws.atomAlpha[last];
                    for (uint i = 0; i < n; i++) {
                        ws.atomPerms[awayIdx * MAX_BN + i] = ws.atomPerms[last * MAX_BN + i];
                    }
                }
                ws.numAtoms--;
                res.dropSteps++;
            }
        }

        // Remove negligible atoms cleanly
        uint wIdx = 0;
        for (uint a = 0; a < ws.numAtoms; a++) {
            if (ws.atomAlpha[a] > 1e-13) {
                if (wIdx != a) {
                    ws.atomAlpha[wIdx] = ws.atomAlpha[a];
                    for (uint i = 0; i < n; i++) {
                        ws.atomPerms[wIdx * MAX_BN + i] = ws.atomPerms[a * MAX_BN + i];
                    }
                }
                wIdx++;
            }
        }
        ws.numAtoms = wIdx;
        rebuild_x_from_atoms(ws, n);
        res.iterations = it + 1;
    }

    res.finalObj = eval_birkhoff(prob, ws);
    res.activeAtoms = ws.numAtoms;

    // Verify doubly stochastic constraints (row sums == 1, col sums == 1)
    double maxErr = 0.0;
    for (uint i = 0; i < n; i++) {
        double rsum = 0.0;
        double csum = 0.0;
        for (uint j = 0; j < n; j++) {
            rsum += ws.X[i * n + j];
            csum += ws.X[j * n + i];
        }
        double er = fabs_d(rsum - 1.0);
        double ec = fabs_d(csum - 1.0);
        if (er > maxErr) maxErr = er;
        if (ec > maxErr) maxErr = ec;
    }
    res.rowColMaxErr = maxErr;
    return res;
}
