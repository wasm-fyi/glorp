module lbfgsb_types;

enum int MAX_N = 128;
enum int MAX_M = 10;
enum int MAX_2M = 20;

// Bound types matching L-BFGS-B convention
enum ubyte BOUND_NONE = 0;
enum ubyte BOUND_LOWER = 1;
enum ubyte BOUND_BOTH = 2;
enum ubyte BOUND_UPPER = 3;

alias EvalFn = double function(const double* x, double* g, int n, int param) @nogc nothrow pure;

struct LbfgsbConfig {
    int m = 8;
    int maxIter = 250;
    double pgtol = 1e-8;
    double factr = 1e7; // machine eps ~2.22e-16 -> ~2.22e-9 relative tolerance
}

struct LbfgsbResult {
    double f;
    double pgNorm;
    int iter;
    int evals;
    int activeBounds;
    bool converged;
}

struct LbfgsbWorkspace {
    int n;
    int m;
    int curM; // number of stored pairs (<= m)
    double theta;

    double[MAX_N] x;
    double[MAX_N] g;
    double[MAX_N] xNew;
    double[MAX_N] gNew;
    double[MAX_N] xCauchy;
    double[MAX_N] d;
    double[MAX_N] l;
    double[MAX_N] u;
    ubyte[MAX_N] boundType;

    // L-BFGS history pairs (oldest at index 0 .. curM-1)
    double[MAX_N][MAX_M] S;
    double[MAX_N][MAX_M] Y;

    // Inner product matrices
    double[MAX_M][MAX_M] SS;
    double[MAX_M][MAX_M] SY;
    double[MAX_M] diagSY;

    // Compact 2m x 2m matrix K and scratch copies
    double[MAX_2M * MAX_2M] Kmat;
    double[MAX_2M * MAX_2M] sysMat;
    double[MAX_2M] pVec;
    double[MAX_2M] cVec;
    double[MAX_2M] wVec;
    double[MAX_2M] rhsVec;

    // Cauchy point & subspace scratch
    double[MAX_N] bpTime;
    int[MAX_N] bpIdx;
    int[MAX_N] freeIdx;
    bool[MAX_N] isFixed;
    double[MAX_N] rc;
    double[MAX_N] du;
    double[MAX_N] sCur;
    double[MAX_N] yCur;
}

// Compute W^T * v into out2m (length 2 * curM): [Y^T v; theta * S^T v].
@nogc nothrow pure
void computeWtVec(const LbfgsbWorkspace* ws, const double* v, double* out2m) {
    int n = ws.n;
    int cm = ws.curM;
    for (int k = 0; k < cm; k++) {
        double yDot = 0.0;
        double sDot = 0.0;
        for (int i = 0; i < n; i++) {
            yDot += ws.Y[k][i] * v[i];
            sDot += ws.S[k][i] * v[i];
        }
        out2m[k] = yDot;
        out2m[cm + k] = ws.theta * sDot;
    }
}

// Compute W * vec2m and accumulate into dst (dst += scale * W * vec2m).
@nogc nothrow pure
void addWVec(const LbfgsbWorkspace* ws, const double* vec2m, double scale, double* dst) {
    int n = ws.n;
    int cm = ws.curM;
    for (int k = 0; k < cm; k++) {
        double wy = scale * vec2m[k];
        double wsScale = scale * ws.theta * vec2m[cm + k];
        for (int i = 0; i < n; i++) {
            dst[i] += wy * ws.Y[k][i] + wsScale * ws.S[k][i];
        }
    }
}

// Build K = [ -D, L^T ; L, theta * S^T S ] of dimension 2 * curM.
@nogc nothrow pure
void buildCompactK(LbfgsbWorkspace* ws) {
    int cm = ws.curM;
    int dim = 2 * cm;
    for (int i = 0; i < dim * MAX_2M; i++) {
        ws.Kmat[i] = 0.0;
    }
    for (int i = 0; i < cm; i++) {
        ws.Kmat[i * MAX_2M + i] = -ws.diagSY[i];
        for (int j = 0; j < i; j++) {
            // L[i, j] = S_i^T Y_j for i > j
            double val = ws.SY[i][j];
            ws.Kmat[(cm + i) * MAX_2M + j] = val;
            ws.Kmat[j * MAX_2M + (cm + i)] = val;
        }
        for (int j = 0; j < cm; j++) {
            ws.Kmat[(cm + i) * MAX_2M + (cm + j)] = ws.theta * ws.SS[i][j];
        }
    }
}

// Solve K * outVec = inVec using ws.sysMat scratch.
@nogc nothrow pure
bool solveCompactK(LbfgsbWorkspace* ws, const double* inVec, double* outVec) {
    import math_util : solveLinearSystem;
    int dim = 2 * ws.curM;
    if (dim == 0) return true;
    for (int i = 0; i < dim; i++) {
        outVec[i] = inVec[i];
        for (int j = 0; j < dim; j++) {
            ws.sysMat[i * MAX_2M + j] = ws.Kmat[i * MAX_2M + j];
        }
    }
    return solveLinearSystem(ws.sysMat.ptr, MAX_2M, outVec, dim);
}
