module simplex_lp;

import types;
import bond_universe;

@nogc nothrow:

// Bounded-variable Revised Simplex solver for M = 40 cashflow rows, N = 183 columns.
// Maintains explicit basis inverse B_inv[M][M] with periodic LU-reinversion every 16 pivots
// to guarantee full floating-point accuracy across V8 and Wasmtime.
struct RevisedSimplexState {
    double[HORIZON_YEARS][TOTAL_VARS] col;  // A matrix stored column-major: col[v][r]
    double[TOTAL_VARS] cost;
    double[TOTAL_VARS] upper;
    double[HORIZON_YEARS] rhs;              // original b = L[t]
    ubyte[TOTAL_VARS] status;               // VAR_BASIC / VAR_LOWER / VAR_UPPER
    int[HORIZON_YEARS] basis;               // basic variable index for row i

    double[HORIZON_YEARS][HORIZON_YEARS] binv; // B^{-1}[row][col]
    double[HORIZON_YEARS] xBasic;           // current basic variable values
    double[HORIZON_YEARS] pi;               // dual multipliers y^T = c_B^T B^{-1}
}

void setIdentityBinv(RevisedSimplexState* st) {
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        for (int j = 0; j < HORIZON_YEARS; ++j) {
            st.binv[i][j] = (i == j) ? 1.0 : 0.0;
        }
    }
}

// Compute effective RHS: b_eff = b - sum_{v in VAR_UPPER} A_v * u_v, then x_B = B^{-1} b_eff
void recomputeBasicValues(RevisedSimplexState* st) {
    double[HORIZON_YEARS] bEff;
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        bEff[i] = st.rhs[i];
    }
    for (int v = 0; v < TOTAL_VARS; ++v) {
        if (st.status[v] == VAR_UPPER) {
            double u = st.upper[v];
            for (int i = 0; i < HORIZON_YEARS; ++i) {
                bEff[i] -= st.col[v][i] * u;
            }
        }
    }
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        double s = 0.0;
        for (int k = 0; k < HORIZON_YEARS; ++k) {
            s += st.binv[i][k] * bEff[k];
        }
        st.xBasic[i] = s;
    }
}

// Reinvert B from scratch using Gauss-Jordan with partial pivoting
bool reinvertBasis(RevisedSimplexState* st) {
    double[HORIZON_YEARS][HORIZON_YEARS] mat;
    for (int r = 0; r < HORIZON_YEARS; ++r) {
        for (int c = 0; c < HORIZON_YEARS; ++c) {
            int bv = st.basis[c];
            mat[r][c] = st.col[bv][r];
            st.binv[r][c] = (r == c) ? 1.0 : 0.0;
        }
    }

    for (int k = 0; k < HORIZON_YEARS; ++k) {
        int piv = k;
        double best = dAbs(mat[k][k]);
        for (int r = k + 1; r < HORIZON_YEARS; ++r) {
            double v = dAbs(mat[r][k]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1.0e-12) {
            return false;
        }
        if (piv != k) {
            for (int c = 0; c < HORIZON_YEARS; ++c) {
                double tmp = mat[k][c];
                mat[k][c] = mat[piv][c];
                mat[piv][c] = tmp;
                double tmp2 = st.binv[k][c];
                st.binv[k][c] = st.binv[piv][c];
                st.binv[piv][c] = tmp2;
            }
        }
        double invDiag = 1.0 / mat[k][k];
        for (int c = 0; c < HORIZON_YEARS; ++c) {
            mat[k][c] *= invDiag;
            st.binv[k][c] *= invDiag;
        }
        for (int r = 0; r < HORIZON_YEARS; ++r) {
            if (r == k) continue;
            double factor = mat[r][k];
            if (dAbs(factor) < 1.0e-15) continue;
            for (int c = 0; c < HORIZON_YEARS; ++c) {
                mat[r][c] -= factor * mat[k][c];
                st.binv[r][c] -= factor * st.binv[k][c];
            }
        }
    }
    recomputeBasicValues(st);
    return true;
}

void computeDuals(RevisedSimplexState* st) {
    for (int j = 0; j < HORIZON_YEARS; ++j) {
        double s = 0.0;
        for (int i = 0; i < HORIZON_YEARS; ++i) {
            s += st.cost[st.basis[i]] * st.binv[i][j];
        }
        st.pi[j] = s;
    }
}

void initProblem(
    RevisedSimplexState* st,
    const ref BondSpec[NUM_BONDS] bonds,
    const ref double[HORIZON_YEARS] liab,
    double reinvRate
) {
    for (int v = 0; v < TOTAL_VARS; ++v) {
        for (int r = 0; r < HORIZON_YEARS; ++r) {
            st.col[v][r] = 0.0;
        }
        st.cost[v] = 0.0;
        st.upper[v] = INF_BOUND;
        st.status[v] = VAR_LOWER;
    }

    for (int t = 0; t < HORIZON_YEARS; ++t) {
        st.rhs[t] = liab[t];
    }

    // 1. Bond cashflow columns (0 .. NUM_BONDS-1)
    for (int j = 0; j < NUM_BONDS; ++j) {
        double cpn = FACE_VALUE * bonds[j].couponRate;
        int mat = bonds[j].maturityYear;
        for (int t = 0; t < mat; ++t) {
            st.col[j][t] = cpn + (t + 1 == mat ? FACE_VALUE : 0.0);
        }
        st.upper[j] = bonds[j].maxUnits;
    }

    // 2. Cash reinvestment carry-forward columns z[0..38]
    int zOff = NUM_BONDS;
    for (int t = 0; t < NUM_REINV; ++t) {
        int v = zOff + t;
        st.col[v][t] = -1.0;
        st.col[v][t + 1] = 1.0 + reinvRate;
        st.upper[v] = INF_BOUND;
    }

    // 3. Surplus cash disposal slacks s[0..39]
    int sOff = zOff + NUM_REINV;
    for (int t = 0; t < NUM_SLACK; ++t) {
        int v = sOff + t;
        st.col[v][t] = -1.0;
        st.upper[v] = INF_BOUND;
    }

    // 4. Artificial variables a[0..39] forming initial identity basis
    int aOff = sOff + NUM_SLACK;
    for (int t = 0; t < NUM_ARTIF; ++t) {
        int v = aOff + t;
        st.col[v][t] = 1.0;
        st.upper[v] = INF_BOUND;
        st.status[v] = VAR_BASIC;
        st.basis[t] = v;
    }

    setIdentityBinv(st);
    recomputeBasicValues(st);
}

// Run bounded revised simplex over variables [0 .. maxActiveVar-1]
int runSimplexLoop(RevisedSimplexState* st, int maxActiveVar, int maxPivots, int* outPivots) {
    enum double OPT_TOL = 1.0e-7;
    enum double PIV_TOL = 1.0e-9;

    int pivots = 0;
    double[HORIZON_YEARS] dCol;

    while (pivots < maxPivots) {
        if ((pivots & 15) == 0 && pivots > 0) {
            if (!reinvertBasis(st)) return -2;
        }
        computeDuals(st);

        // Dantzig steepest-reduced-cost pricing across non-basic variables
        int enterVar = -1;
        int enterDir = 0; // +1 if increasing from LOWER, -1 if decreasing from UPPER
        double bestRc = OPT_TOL;

        for (int v = 0; v < maxActiveVar; ++v) {
            if (st.status[v] == VAR_BASIC) continue;
            double piA = 0.0;
            for (int i = 0; i < HORIZON_YEARS; ++i) {
                piA += st.pi[i] * st.col[v][i];
            }
            double rc = st.cost[v] - piA;
            if (st.status[v] == VAR_LOWER) {
                if (-rc > bestRc) {
                    bestRc = -rc;
                    enterVar = v;
                    enterDir = 1;
                }
            } else {
                // VAR_UPPER: decreasing reduces cost when rc > 0
                if (rc > bestRc) {
                    bestRc = rc;
                    enterVar = v;
                    enterDir = -1;
                }
            }
        }

        if (enterVar < 0) {
            *outPivots = pivots;
            return 0; // optimal!
        }

        // Compute FTRAN direction d = B^{-1} * A_{enterVar}
        for (int i = 0; i < HORIZON_YEARS; ++i) {
            double s = 0.0;
            for (int k = 0; k < HORIZON_YEARS; ++k) {
                s += st.binv[i][k] * st.col[enterVar][k];
            }
            dCol[i] = s;
        }

        // Bounded-variable minimum ratio test
        double theta = st.upper[enterVar];
        int leaveRow = -1;
        ubyte leaveToStatus = (enterDir > 0) ? VAR_UPPER : VAR_LOWER;
        bool flipOnly = (theta < INF_BOUND * 0.5);

        for (int i = 0; i < HORIZON_YEARS; ++i) {
            int bv = st.basis[i];
            double dir = (enterDir > 0) ? dCol[i] : -dCol[i];
            if (dir > PIV_TOL) {
                double ratio = st.xBasic[i] / dir;
                if (ratio < 0.0) ratio = 0.0;
                if (ratio < theta - 1.0e-11 || (dAbs(ratio - theta) <= 1.0e-11 && leaveRow >= 0 && bv < st.basis[leaveRow])) {
                    theta = ratio;
                    leaveRow = i;
                    leaveToStatus = VAR_LOWER;
                    flipOnly = false;
                }
            } else if (dir < -PIV_TOL && st.upper[bv] < INF_BOUND * 0.5) {
                double ratio = (st.upper[bv] - st.xBasic[i]) / (-dir);
                if (ratio < 0.0) ratio = 0.0;
                if (ratio < theta - 1.0e-11 || (dAbs(ratio - theta) <= 1.0e-11 && leaveRow >= 0 && bv < st.basis[leaveRow])) {
                    theta = ratio;
                    leaveRow = i;
                    leaveToStatus = VAR_UPPER;
                    flipOnly = false;
                }
            }
        }

        if (theta >= INF_BOUND * 0.5 && leaveRow < 0) {
            *outPivots = pivots;
            return -3; // unbounded
        }

        // Update basic variable values
        for (int i = 0; i < HORIZON_YEARS; ++i) {
            double step = (enterDir > 0) ? dCol[i] * theta : -dCol[i] * theta;
            st.xBasic[i] -= step;
            if (st.xBasic[i] < 0.0 && st.xBasic[i] > -1.0e-9) st.xBasic[i] = 0.0;
        }

        if (flipOnly) {
            // Entering non-basic variable hits its opposite bound without changing basis
            st.status[enterVar] = (enterDir > 0) ? VAR_UPPER : VAR_LOWER;
            ++pivots;
            continue;
        }

        // Pivot: update B^{-1} using elementary row operation on leaveRow
        double pivVal = dCol[leaveRow];
        double invPiv = 1.0 / pivVal;
        for (int c = 0; c < HORIZON_YEARS; ++c) {
            st.binv[leaveRow][c] *= invPiv;
        }
        for (int r = 0; r < HORIZON_YEARS; ++r) {
            if (r == leaveRow) continue;
            double factor = dCol[r];
            if (dAbs(factor) < 1.0e-15) continue;
            for (int c = 0; c < HORIZON_YEARS; ++c) {
                st.binv[r][c] -= factor * st.binv[leaveRow][c];
            }
        }

        int leaveVar = st.basis[leaveRow];
        st.status[leaveVar] = leaveToStatus;
        st.status[enterVar] = VAR_BASIC;
        st.basis[leaveRow] = enterVar;
        st.xBasic[leaveRow] = (enterDir > 0) ? theta : (st.upper[enterVar] - theta);
        if (st.xBasic[leaveRow] < 0.0) st.xBasic[leaveRow] = 0.0;

        ++pivots;
    }

    *outPivots = pivots;
    return -4; // max iterations
}

void solvePensionAlm(
    const ref YieldCurveParams yc,
    const ref BondSpec[NUM_BONDS] bonds,
    const ref double[HORIZON_YEARS] liab,
    AlmScenarioResult* res
) {
    RevisedSimplexState st;
    initProblem(&st, bonds, liab, yc.reinvRate);

    int aOff = NUM_BONDS + NUM_REINV + NUM_SLACK;
    // Phase I: minimize sum of artificial variables
    for (int v = 0; v < aOff; ++v) st.cost[v] = 0.0;
    for (int v = aOff; v < TOTAL_VARS; ++v) st.cost[v] = 1.0;

    int rc1 = runSimplexLoop(&st, TOTAL_VARS, 1500, &res.phase1Pivots);
    if (rc1 != 0) {
        res.status = rc1;
        return;
    }

    double artifSum = 0.0;
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        if (st.basis[i] >= aOff) {
            artifSum += st.xBasic[i];
        }
    }
    if (artifSum > 1.0e-4) {
        res.status = -1; // infeasible
        return;
    }

    // Drive any degenerate zero-valued artificial variables out of the basis
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        if (st.basis[i] >= aOff) {
            int repl = -1;
            double bestPiv = 1.0e-7;
            for (int v = 0; v < aOff; ++v) {
                if (st.status[v] != VAR_LOWER) continue;
                double s = 0.0;
                for (int k = 0; k < HORIZON_YEARS; ++k) {
                    s += st.binv[i][k] * st.col[v][k];
                }
                if (dAbs(s) > bestPiv) {
                    bestPiv = dAbs(s);
                    repl = v;
                }
            }
            if (repl >= 0) {
                double[HORIZON_YEARS] dCol;
                for (int r = 0; r < HORIZON_YEARS; ++r) {
                    double s = 0.0;
                    for (int k = 0; k < HORIZON_YEARS; ++k) s += st.binv[r][k] * st.col[repl][k];
                    dCol[r] = s;
                }
                double invP = 1.0 / dCol[i];
                for (int c = 0; c < HORIZON_YEARS; ++c) st.binv[i][c] *= invP;
                for (int r = 0; r < HORIZON_YEARS; ++r) {
                    if (r == i) continue;
                    double f = dCol[r];
                    for (int c = 0; c < HORIZON_YEARS; ++c) st.binv[r][c] -= f * st.binv[i][c];
                }
                st.status[st.basis[i]] = VAR_LOWER;
                st.status[repl] = VAR_BASIC;
                st.basis[i] = repl;
            }
        }
    }
    if (!reinvertBasis(&st)) {
        res.status = -2;
        return;
    }

    // Phase II: minimize bond dedication cost (reinvestment & slack have zero direct cost)
    for (int j = 0; j < NUM_BONDS; ++j) st.cost[j] = bonds[j].dirtyPrice;
    for (int v = NUM_BONDS; v < aOff; ++v) st.cost[v] = 0.0;

    int rc2 = runSimplexLoop(&st, aOff, 2500, &res.phase2Pivots);
    if (rc2 != 0) {
        res.status = rc2;
        return;
    }

    // Extract primal solution
    double[TOTAL_VARS] xVal;
    for (int v = 0; v < TOTAL_VARS; ++v) {
        xVal[v] = (st.status[v] == VAR_UPPER) ? st.upper[v] : 0.0;
    }
    for (int i = 0; i < HORIZON_YEARS; ++i) {
        xVal[st.basis[i]] = st.xBasic[i];
    }

    double totCost = 0.0;
    double durSum = 0.0;
    double convSum = 0.0;
    for (int j = 0; j < NUM_BONDS; ++j) {
        res.units[j] = xVal[j];
        double val = xVal[j] * bonds[j].dirtyPrice;
        totCost += val;
        durSum += val * bonds[j].macaulayDur;
        convSum += val * bonds[j].convexity;
    }

    double pvLiab = 0.0;
    for (int t = 0; t < HORIZON_YEARS; ++t) {
        double r = spotRate(yc, t + 1);
        pvLiab += liab[t] / dPow1p(r, t + 1);
    }

    int sOff = NUM_BONDS + NUM_REINV;
    double maxSurp = 0.0;
    for (int t = 0; t < NUM_SLACK; ++t) {
        if (xVal[sOff + t] > maxSurp) maxSurp = xVal[sOff + t];
    }

    res.status = 0;
    res.totalCost = totCost;
    res.totalLiabilityPv = pvLiab;
    res.portfolioDur = totCost > 0.0 ? durSum / totCost : 0.0;
    res.portfolioConv = totCost > 0.0 ? convSum / totCost : 0.0;
    res.terminalSurplus = xVal[sOff + HORIZON_YEARS - 1];
    res.maxAnnualSurplus = maxSurp;
}
