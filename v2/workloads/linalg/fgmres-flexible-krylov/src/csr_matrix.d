module csr_matrix;

import core.simd;
import ldc.simd;

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double sqrt64(double val);

pragma(LDC_intrinsic, "llvm.fabs.f64")
double fabs64(double val);

enum uint MAX_N = 640;
enum uint MAX_NNZ = 5120;

struct CsrMatrix {
    uint n;
    uint nnz;
    uint[MAX_N + 1] rowPtr;
    uint[MAX_NNZ] colIdx;
    double[MAX_NNZ] values;
    uint[MAX_N] diagIdx; // index in colIdx/values of diagonal entry A(i,i)
}

double dotSimd(const(double)* a, const(double)* b, uint n) {
    double2 acc = [0.0, 0.0];
    uint i = 0;
    for (; i + 1 < n; i += 2) {
        double2 va = loadUnaligned!double2(a + i);
        double2 vb = loadUnaligned!double2(b + i);
        acc += va * vb;
    }
    double sum = acc[0] + acc[1];
    if (i < n) {
        sum += a[i] * b[i];
    }
    return sum;
}

double norm2Simd(const(double)* a, uint n) {
    return sqrt64(dotSimd(a, a, n));
}

void axpySimd(double alpha, const(double)* x, double* y, uint n) {
    double2 va = alpha;
    uint i = 0;
    for (; i + 1 < n; i += 2) {
        double2 vx = loadUnaligned!double2(x + i);
        double2 vy = loadUnaligned!double2(y + i);
        storeUnaligned!double2(vy + va * vx, y + i);
    }
    if (i < n) {
        y[i] += alpha * x[i];
    }
}

void scaleCopySimd(double alpha, const(double)* x, double* y, uint n) {
    double2 va = alpha;
    uint i = 0;
    for (; i + 1 < n; i += 2) {
        double2 vx = loadUnaligned!double2(x + i);
        storeUnaligned!double2(va * vx, y + i);
    }
    if (i < n) {
        y[i] = alpha * x[i];
    }
}

void zeroVec(double* x, uint n) {
    for (uint i = 0; i < n; i++) {
        x[i] = 0.0;
    }
}

void copyVec(const(double)* src, double* dst, uint n) {
    for (uint i = 0; i < n; i++) {
        dst[i] = src[i];
    }
}

void spmv(const(CsrMatrix)* A, const(double)* x, double* y) {
    const uint n = A.n;
    for (uint i = 0; i < n; i++) {
        const uint start = A.rowPtr[i];
        const uint end = A.rowPtr[i + 1];
        double sum = 0.0;
        for (uint k = start; k < end; k++) {
            sum += A.values[k] * x[A.colIdx[k]];
        }
        y[i] = sum;
    }
}

/// Computes r = b - A*x and returns ||r||_2.
double computeResidual(const(CsrMatrix)* A, const(double)* b, const(double)* x, double* r) {
    const uint n = A.n;
    double2 acc = [0.0, 0.0];
    for (uint i = 0; i < n; i++) {
        const uint start = A.rowPtr[i];
        const uint end = A.rowPtr[i + 1];
        double ax = 0.0;
        for (uint k = start; k < end; k++) {
            ax += A.values[k] * x[A.colIdx[k]];
        }
        r[i] = b[i] - ax;
    }
    uint i = 0;
    for (; i + 1 < n; i += 2) {
        double2 vr = loadUnaligned!double2(r + i);
        acc += vr * vr;
    }
    double sum = acc[0] + acc[1];
    if (i < n) sum += r[i] * r[i];
    return sqrt64(sum);
}

/// Builds an anisotropic 2D convection-diffusion-reaction finite-volume CSR matrix
/// on an (nx x ny) grid with nonsymmetric upwind/skew advection and spatially
/// varying diffusivity.
void buildConvectionDiffusion2D(
    CsrMatrix* A,
    uint nx,
    uint ny,
    double kx,
    double ky,
    double vx,
    double vy,
    double reaction,
    double* bOut,
    double* xTrueOut
) {
    const uint n = nx * ny;
    A.n = n;
    uint ptr = 0;

    for (uint j = 0; j < ny; j++) {
        for (uint i = 0; i < nx; i++) {
            const uint row = j * nx + i;
            A.rowPtr[row] = ptr;

            // Spatially varying diffusivity modulation
            double mod = 1.0 + 0.35 * ((cast(double)((i * 7 + j * 13) & 7)) / 7.0);
            double dx = kx * mod;
            double dy = ky * (1.2 - 0.25 * ((cast(double)((i * 5 + j * 3) & 7)) / 7.0));

            // Upwind / skewed convection coefficients
            double cx = vx * (1.0 + 0.25 * (cast(double)j / cast(double)ny));
            double cy = vy * (1.0 - 0.20 * (cast(double)i / cast(double)nx));

            double diag = 2.0 * dx + 2.0 * dy + reaction + fabs64(cx) + fabs64(cy);

            if (j > 0) {
                A.colIdx[ptr] = row - nx;
                A.values[ptr] = -dy - (cy > 0.0 ? cy : 0.0);
                ptr++;
            }
            if (i > 0) {
                A.colIdx[ptr] = row - 1;
                A.values[ptr] = -dx - (cx > 0.0 ? cx : 0.0);
                ptr++;
            }

            A.diagIdx[row] = ptr;
            A.colIdx[ptr] = row;
            A.values[ptr] = diag;
            ptr++;

            if (i + 1 < nx) {
                A.colIdx[ptr] = row + 1;
                A.values[ptr] = -dx + (cx < 0.0 ? cx : 0.0);
                ptr++;
            }
            if (j + 1 < ny) {
                A.colIdx[ptr] = row + nx;
                A.values[ptr] = -dy + (cy < 0.0 ? cy : 0.0);
                ptr++;
            }
        }
    }
    A.rowPtr[n] = ptr;
    A.nnz = ptr;

    // Synthesize ground-truth solution and exact RHS b = A * x_true
    for (uint r = 0; r < n; r++) {
        uint ix = r % nx;
        uint iy = r / nx;
        double u = cast(double)(ix + 1) / cast(double)(nx + 1);
        double v = cast(double)(iy + 1) / cast(double)(ny + 1);
        xTrueOut[r] = u * (1.0 - u) * 2.5 + v * (1.0 - v) * 1.75 + 0.15 * cast(double)((r * 17) % 11) / 11.0;
    }
    spmv(A, xTrueOut, bOut);
}

/// Builds a coupled 2-field advection-reaction nonsymmetric system (2 unknowns per node)
/// over an (nx x ny) grid, testing strong off-diagonal cross-field coupling.
void buildCoupledAdvectionReaction(
    CsrMatrix* A,
    uint nx,
    uint ny,
    double coupling,
    double* bOut,
    double* xTrueOut
) {
    const uint nodes = nx * ny;
    const uint n = 2 * nodes;
    A.n = n;
    uint ptr = 0;

    for (uint j = 0; j < ny; j++) {
        for (uint i = 0; i < nx; i++) {
            const uint cell = j * nx + i;
            for (uint field = 0; field < 2; field++) {
                const uint row = 2 * cell + field;
                A.rowPtr[row] = ptr;

                double diff = (field == 0) ? 1.4 : 0.95;
                double adv = (field == 0) ? 0.65 : -0.45;
                double diag = 4.0 * diff + fabs64(adv) + 0.35 + 0.15 * cast(double)((i + 2 * j) & 3);

                if (j > 0) {
                    A.colIdx[ptr] = 2 * (cell - nx) + field;
                    A.values[ptr] = -diff;
                    ptr++;
                }
                if (i > 0) {
                    A.colIdx[ptr] = 2 * (cell - 1) + field;
                    A.values[ptr] = -diff - (adv > 0.0 ? adv : 0.0);
                    ptr++;
                }
                if (field == 1) {
                    // Skew coupling from field 0 to field 1
                    A.colIdx[ptr] = 2 * cell;
                    A.values[ptr] = -coupling * (0.8 + 0.4 * cast(double)((i + j) & 1));
                    ptr++;
                }

                A.diagIdx[row] = ptr;
                A.colIdx[ptr] = row;
                A.values[ptr] = diag;
                ptr++;

                if (field == 0) {
                    // Opposite-sign skew coupling from field 1 to field 0
                    A.colIdx[ptr] = 2 * cell + 1;
                    A.values[ptr] = coupling * 0.75;
                    ptr++;
                }
                if (i + 1 < nx) {
                    A.colIdx[ptr] = 2 * (cell + 1) + field;
                    A.values[ptr] = -diff + (adv < 0.0 ? adv : 0.0);
                    ptr++;
                }
                if (j + 1 < ny) {
                    A.colIdx[ptr] = 2 * (cell + nx) + field;
                    A.values[ptr] = -diff;
                    ptr++;
                }
            }
        }
    }
    A.rowPtr[n] = ptr;
    A.nnz = ptr;

    for (uint r = 0; r < n; r++) {
        uint c = r >> 1;
        uint f = r & 1;
        xTrueOut[r] = (f == 0 ? 1.0 : -0.6) * (0.3 + 0.7 * cast(double)((c * 29 + 5) % 31) / 31.0);
    }
    spmv(A, xTrueOut, bOut);
}
