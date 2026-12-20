module sparse_rect;

import math_det;

@nogc nothrow:

enum uint MAX_ROWS = 800;
enum uint MAX_COLS = 800;
enum uint MAX_NNZ = 8192;

struct SparseRectCSR {
    uint m;
    uint n;
    uint nnz;
    uint[MAX_ROWS + 1] rowPtr;
    uint[MAX_NNZ] colIdx;
    double[MAX_NNZ] vals;
}

void csrReset(ref SparseRectCSR a, uint m, uint n) @safe {
    a.m = m;
    a.n = n;
    a.nnz = 0;
    for (uint i = 0; i <= m; i++) {
        a.rowPtr[i] = 0;
    }
}

// Implicit forward SpMV: y = A * x  (y length m, x length n)
void matvecA(const ref SparseRectCSR a, const(double)* x, double* y) @trusted {
    for (uint i = 0; i < a.m; i++) {
        const uint start = a.rowPtr[i];
        const uint end = a.rowPtr[i + 1];
        double sum = 0.0;
        for (uint k = start; k < end; k++) {
            sum += a.vals[k] * x[a.colIdx[k]];
        }
        y[i] = sum;
    }
}

// Implicit adjoint SpMV: z = A^T * y  (z length n, y length m)
void matvecAT(const ref SparseRectCSR a, const(double)* y, double* z) @trusted {
    for (uint j = 0; j < a.n; j++) {
        z[j] = 0.0;
    }
    for (uint i = 0; i < a.m; i++) {
        const double yi = y[i];
        const uint start = a.rowPtr[i];
        const uint end = a.rowPtr[i + 1];
        for (uint k = start; k < end; k++) {
            z[a.colIdx[k]] += a.vals[k] * yi;
        }
    }
}

// Column 2-norm squared diag(A^T A) for diagonal Jacobi preconditioning
void computeColNormSq(const ref SparseRectCSR a, double* d) @trusted {
    for (uint j = 0; j < a.n; j++) d[j] = 0.0;
    for (uint k = 0; k < a.nnz; k++) {
        double v = a.vals[k];
        d[a.colIdx[k]] += v * v;
    }
    for (uint j = 0; j < a.n; j++) {
        if (d[j] < 1e-12) d[j] = 1.0;
    }
}

double vecDot(uint n, const(double)* a, const(double)* b) @trusted {
    double s = 0.0;
    for (uint i = 0; i < n; i++) s += a[i] * b[i];
    return s;
}

double vecNorm2(uint n, const(double)* a) @trusted {
    return detSqrt(vecDot(n, a, a));
}

// Build overdetermined (m > n) sparse least-squares matrix with full column rank
// combining structured finite-difference/interpolation rows and sparse tomographic rays.
void buildOverdeterminedSystem(ref SparseRectCSR a, uint m, uint n, ulong seed) @safe {
    csrReset(a, m, n);
    ulong rng = seed;
    uint idx = 0;

    for (uint i = 0; i < m; i++) {
        a.rowPtr[i] = idx;
        if (i < n) {
            // Regularized anchor row guaranteeing full column rank
            a.colIdx[idx] = i;
            a.vals[idx++] = 2.4 + 0.3 * cast(double)(i % 5);
            if (i + 1 < n) {
                a.colIdx[idx] = i + 1;
                a.vals[idx++] = -0.65;
            }
            if (i + 3 < n) {
                a.colIdx[idx] = i + 3;
                a.vals[idx++] = 0.25;
            }
        } else {
            // Sparse multi-point observation / tomographic ray row (6 entries)
            uint base = ((i - n) * 13 + cast(uint)(splitmix64(rng) % n)) % n;
            uint[6] cols;
            uint cnt = 0;
            for (uint t = 0; t < 6; t++) {
                uint c = (base + t * (1 + cast(uint)(splitmix64(rng) % 19))) % n;
                bool dup = false;
                for (uint u = 0; u < cnt; u++) {
                    if (cols[u] == c) { dup = true; break; }
                }
                if (!dup) cols[cnt++] = c;
            }
            // Insertion sort column indices for clean CSR structure
            for (uint p = 1; p < cnt; p++) {
                uint key = cols[p];
                int q = cast(int)p - 1;
                while (q >= 0 && cols[q] > key) {
                    cols[q + 1] = cols[q];
                    q--;
                }
                cols[q + 1] = key;
            }
            for (uint p = 0; p < cnt; p++) {
                double sgn = ((splitmix64(rng) & 1) == 0) ? 1.0 : -1.0;
                double mag = 0.4 + 0.8 * (cast(double)(splitmix64(rng) % 1000) / 1000.0);
                a.colIdx[idx] = cols[p];
                a.vals[idx++] = sgn * mag;
            }
        }
    }
    a.rowPtr[m] = idx;
    a.nnz = idx;
}

// Build underdetermined (m < n) full-row-rank sparse matrix for Craig's minimum-norm CGNE
void buildUnderdeterminedSystem(ref SparseRectCSR a, uint m, uint n, ulong seed) @safe {
    csrReset(a, m, n);
    ulong rng = seed;
    uint idx = 0;

    for (uint i = 0; i < m; i++) {
        a.rowPtr[i] = idx;
        uint[7] cols;
        uint cnt = 0;
        // Include diagonal-like anchor column i to guarantee full row rank
        cols[cnt++] = i;
        uint extra_base = (i * 29 + 7) % n;
        for (uint t = 0; t < 6; t++) {
            uint c = (extra_base + t * (3 + cast(uint)(splitmix64(rng) % 23))) % n;
            bool dup = false;
            for (uint u = 0; u < cnt; u++) {
                if (cols[u] == c) { dup = true; break; }
            }
            if (!dup) cols[cnt++] = c;
        }
        for (uint p = 1; p < cnt; p++) {
            uint key = cols[p];
            int q = cast(int)p - 1;
            while (q >= 0 && cols[q] > key) {
                cols[q + 1] = cols[q];
                q--;
            }
            cols[q + 1] = key;
        }
        for (uint p = 0; p < cnt; p++) {
            double val = (cols[p] == i)
                ? (2.6 + 0.2 * cast(double)(i % 4))
                : (((splitmix64(rng) & 1) == 0 ? 1.0 : -1.0) * (0.25 + 0.55 * (cast(double)(splitmix64(rng) % 1000) / 1000.0)));
            a.colIdx[idx] = cols[p];
            a.vals[idx++] = val;
        }
    }
    a.rowPtr[m] = idx;
    a.nnz = idx;
}
