module sparse;

import mem;

const uint MAX_N = 400;
const uint MAX_NNZ = 4096;

struct CsrMatrix {
    uint n;
    uint nnz;
    uint[MAX_N + 1] row_ptr;
    uint[MAX_NNZ] col_idx;
    double[MAX_NNZ] vals;
}

fn void csr_reset(CsrMatrix* a, uint n) {
    a.n = n;
    a.nnz = 0;
    for (uint i = 0; i <= n; i++) {
        a.row_ptr[i] = 0;
    }
}

fn void csr_matvec(CsrMatrix* a, double* x, double* y) {
    uint n = a.n;
    for (uint i = 0; i < n; i++) {
        uint start = a.row_ptr[i];
        uint end = a.row_ptr[i + 1];
        double sum = 0.0;
        for (uint k = start; k < end; k++) {
            sum += a.vals[k] * x[a.col_idx[k]];
        }
        y[i] = sum;
    }
}

fn double vec_dot(uint n, double* x, double* y) {
    double sum = 0.0;
    for (uint i = 0; i < n; i++) {
        sum += x[i] * y[i];
    }
    return sum;
}

fn double vec_norm2(uint n, double* x) {
    return mem::sqrt_d(vec_dot(n, x, x));
}

// 2D nonsymmetric convection-diffusion-reaction operator on nx * ny grid
// with swirling velocity field producing complex dominant eigenpairs.
fn void build_convection_diffusion_2d(CsrMatrix* a, uint nx, uint ny, double peclet, double reaction) {
    uint n = nx * ny;
    csr_reset(a, n);
    double h = 1.0 / (double)(nx + 1);
    double inv_h2 = 1.0 / (h * h);
    double inv_2h = 1.0 / (2.0 * h);

    uint idx = 0;
    for (uint j = 0; j < ny; j++) {
        double y_coord = (double)(j + 1) * h - 0.5;
        for (uint i = 0; i < nx; i++) {
            double x_coord = (double)(i + 1) * h - 0.5;
            uint row = j * nx + i;
            a.row_ptr[row] = idx;

            // Swirling nonsymmetric advection field: u = -peclet * y, v = peclet * x + 0.35 * peclet
            double vx = -peclet * y_coord + 0.15 * peclet;
            double vy = peclet * x_coord + 0.25 * peclet;

            // Upwind + central mix for strong nonsymmetry without losing spectral separation
            double c_left = -inv_h2 - vx * inv_2h;
            double c_right = -inv_h2 + vx * inv_2h;
            double c_down = -inv_h2 - vy * inv_2h;
            double c_up = -inv_h2 + vy * inv_2h;
            double c_diag = 4.0 * inv_h2 + reaction + 0.12 * peclet * (x_coord - y_coord);

            if (j > 0) {
                a.col_idx[idx] = row - nx;
                a.vals[idx++] = c_down;
            }
            if (i > 0) {
                a.col_idx[idx] = row - 1;
                a.vals[idx++] = c_left;
            }
            a.col_idx[idx] = row;
            a.vals[idx++] = c_diag;
            if (i + 1 < nx) {
                a.col_idx[idx] = row + 1;
                a.vals[idx++] = c_right;
            }
            if (j + 1 < ny) {
                a.col_idx[idx] = row + nx;
                a.vals[idx++] = c_up;
            }
        }
    }
    a.row_ptr[n] = idx;
    a.nnz = idx;
}

// Nonsymmetric coupled oscillator / shifted skew-symmetric sparse operator
// with well-separated complex eigenvalues and real dominant modes.
fn void build_skew_coupled_operator(CsrMatrix* a, uint n, ulong seed) {
    csr_reset(a, n);
    ulong rng = seed;
    uint idx = 0;

    for (uint i = 0; i < n; i++) {
        a.row_ptr[i] = idx;
        if (i >= 3) {
            a.col_idx[idx] = i - 3;
            a.vals[idx++] = -0.85 - 0.04 * (double)(i % 5);
        }
        if (i >= 1) {
            a.col_idx[idx] = i - 1;
            a.vals[idx++] = -1.75 + 0.05 * (double)((i * 3) % 7);
        }
        double diag = 6.2 + 1.8 * ((double)(n - 1 - i) / (double)n) + (double)(mem::splitmix64(&rng) % 100) * 0.002;
        a.col_idx[idx] = i;
        a.vals[idx++] = diag;

        if (i + 1 < n) {
            a.col_idx[idx] = i + 1;
            a.vals[idx++] = 1.65 + 0.03 * (double)(i % 6);
        }
        if (i + 3 < n) {
            a.col_idx[idx] = i + 3;
            a.vals[idx++] = 0.72 + 0.02 * (double)((i * 5) % 4);
        }
        // Long-range sparse nonsymmetric coupling
        uint j_far = (i * 37 + 19) % n;
        if (j_far != i && j_far != i - 1 && j_far != i + 1 && j_far != i - 3 && j_far != i + 3) {
            a.col_idx[idx] = j_far;
            a.vals[idx++] = (i & 1) == 0 ? 0.45 : -0.38;
        }
    }
    a.row_ptr[n] = idx;
    a.nnz = idx;
}
