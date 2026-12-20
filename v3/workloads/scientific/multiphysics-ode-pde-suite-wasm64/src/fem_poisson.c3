module fem_poisson;

import math_util;

// P1 Finite-Element 2D Elliptic PDE Solver:
//   -div(kappa(x, y) grad u) = f(x, y)  on [0, 1]^2, u = 0 on boundary
// Triangulated structured mesh (24 x 24 nodes = 576 DOFs, 1058 P1 triangles),
// assembled into Compressed Sparse Row (CSR) format and solved with Jacobi PCG
// using SIMD128 double[<2>] vector operations.

const int NX = 24;
const int NY = 24;
const int NDOF = NX * NY;           // 576
const int MAX_NNZ = NDOF * 7;       // max 7-point stencil on triangulated grid

struct FemWorkspace {
    double[NDOF] x_coord;
    double[NDOF] y_coord;
    bool[NDOF] is_boundary;

    // CSR matrix storage
    int[NDOF + 1] row_ptr;
    int[MAX_NNZ] col_idx;
    double[MAX_NNZ] val;
    double[NDOF] diag_inv;

    // RHS and PCG vectors
    double[NDOF] rhs;
    double[NDOF] u;
    double[NDOF] r;
    double[NDOF] z;
    double[NDOF] p;
    double[NDOF] ap;
}

FemWorkspace g_fem;

fn double diffusivity(double x, double y) {
    return 1.0 + 0.45 * math_util::sin_d(math_util::PI * x) * math_util::cos_d(math_util::PI * y)
               + 0.20 * x * (1.0 - y);
}

fn double source_term(double x, double y) {
    double sx = math_util::sin_d(math_util::PI * x);
    double sy = math_util::sin_d(math_util::PI * y);
    double s2x = math_util::sin_d(2.0 * math_util::PI * x);
    double s2y = math_util::sin_d(2.0 * math_util::PI * y);
    return 2.0 * math_util::PI * math_util::PI * sx * sy + 3.5 * s2x * s2y;
}

fn void csr_add_entry(FemWorkspace* w, int row, int col, double v) {
    int start = w.row_ptr[row];
    int end = w.row_ptr[row + 1];
    for (int k = start; k < end; k++) {
        if (w.col_idx[k] == col) {
            w.val[k] += v;
            return;
        }
    }
}

fn void assemble_triangle(FemWorkspace* w, int n0, int n1, int n2) {
    double x0 = w.x_coord[n0];
    double y0 = w.y_coord[n0];
    double x1 = w.x_coord[n1];
    double y1 = w.y_coord[n1];
    double x2 = w.x_coord[n2];
    double y2 = w.y_coord[n2];

    double det = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    double area = 0.5 * math_util::fabs(det);
    double inv2a = 1.0 / det;

    // P1 basis function gradients (constant per triangle)
    double[3] gx = { (y1 - y2) * inv2a, (y2 - y0) * inv2a, (y0 - y1) * inv2a };
    double[3] gy = { (x2 - x1) * inv2a, (x0 - x2) * inv2a, (x1 - x0) * inv2a };

    // 3-point midpoint quadrature for variable diffusivity and source term
    double mx0 = 0.5 * (x0 + x1);
    double my0 = 0.5 * (y0 + y1);
    double mx1 = 0.5 * (x1 + x2);
    double my1 = 0.5 * (y1 + y2);
    double mx2 = 0.5 * (x2 + x0);
    double my2 = 0.5 * (y2 + y0);

    double k_avg = (diffusivity(mx0, my0) + diffusivity(mx1, my1) + diffusivity(mx2, my2)) / 3.0;
    double f0 = source_term(mx0, my0);
    double f1 = source_term(mx1, my1);
    double f2 = source_term(mx2, my2);

    // Midpoint basis evaluations: phi_0 = 0.5 on edges 0-1 and 2-0, 0 on 1-2
    double[3] fe = {
        (area / 3.0) * (0.5 * f0 + 0.5 * f2),
        (area / 3.0) * (0.5 * f0 + 0.5 * f1),
        (area / 3.0) * (0.5 * f1 + 0.5 * f2)
    };

    int[3] nodes = { n0, n1, n2 };
    for (int i = 0; i < 3; i++) {
        int ni = nodes[i];
        if (w.is_boundary[ni]) continue;
        w.rhs[ni] += fe[i];
        for (int j = 0; j < 3; j++) {
            int nj = nodes[j];
            if (w.is_boundary[nj]) continue;
            double ke = k_avg * area * (gx[i] * gx[j] + gy[i] * gy[j]);
            csr_add_entry(w, ni, nj, ke);
        }
    }
}

fn double simd_dot(double* a, double* b, int n) {
    double[<2>] acc = { 0.0, 0.0 };
    int i = 0;
    while (i + 1 < n) {
        double[<2>] va = { a[i], a[i + 1] };
        double[<2>] vb = { b[i], b[i + 1] };
        acc += va * vb;
        i += 2;
    }
    double sum = acc[0] + acc[1];
    if (i < n) sum += a[i] * b[i];
    return sum;
}

fn void simd_axpy(double* y, double* x, double alpha, int n) {
    double[<2>] va = { alpha, alpha };
    int i = 0;
    while (i + 1 < n) {
        double[<2>] vy = { y[i], y[i + 1] };
        double[<2>] vx = { x[i], x[i + 1] };
        double[<2>] res = vy + va * vx;
        y[i] = res[0];
        y[i + 1] = res[1];
        i += 2;
    }
    if (i < n) y[i] += alpha * x[i];
}

fn void spmv_csr(FemWorkspace* w, double* x, double* y) {
    for (int i = 0; i < NDOF; i++) {
        double sum = 0.0;
        int start = w.row_ptr[i];
        int end = w.row_ptr[i + 1];
        for (int k = start; k < end; k++) {
            sum += w.val[k] * x[w.col_idx[k]];
        }
        y[i] = sum;
    }
}

fn ulong run_fem_poisson() {
    FemWorkspace* w = &g_fem;
    double hx = 1.0 / (double)(NX - 1);
    double hy = 1.0 / (double)(NY - 1);

    // 1. Build mesh coordinates with gentle smooth distortion to make elements non-uniform
    for (int j = 0; j < NY; j++) {
        for (int i = 0; i < NX; i++) {
            int id = j * NX + i;
            double xi = (double)i * hx;
            double yi = (double)j * hy;
            bool bnd = (i == 0 || i == NX - 1 || j == 0 || j == NY - 1);
            w.is_boundary[id] = bnd;
            if (!bnd) {
                xi += 0.12 * hx * math_util::sin_d(math_util::PI * xi) * math_util::sin_d(2.0 * math_util::PI * yi);
                yi += 0.12 * hy * math_util::sin_d(2.0 * math_util::PI * xi) * math_util::sin_d(math_util::PI * yi);
            }
            w.x_coord[id] = xi;
            w.y_coord[id] = yi;
            w.rhs[id] = 0.0;
            w.u[id] = 0.0;
        }
    }

    // 2. Build CSR sparsity pattern for 7-point triangulated mesh (diagonal along (+1,+1))
    int nnz = 0;
    for (int j = 0; j < NY; j++) {
        for (int i = 0; i < NX; i++) {
            int id = j * NX + i;
            w.row_ptr[id] = nnz;
            if (w.is_boundary[id]) {
                w.col_idx[nnz] = id;
                w.val[nnz] = 1.0;
                nnz++;
            } else {
                // Up to 7 neighbors: (i-1,j-1), (i,j-1), (i-1,j), (i,j), (i+1,j), (i,j+1), (i+1,j+1)
                int[7] cand = {
                    (j - 1) * NX + (i - 1),
                    (j - 1) * NX + i,
                    j * NX + (i - 1),
                    id,
                    j * NX + (i + 1),
                    (j + 1) * NX + i,
                    (j + 1) * NX + (i + 1)
                };
                for (int c = 0; c < 7; c++) {
                    int nb = cand[c];
                    if (!w.is_boundary[nb]) {
                        w.col_idx[nnz] = nb;
                        w.val[nnz] = 0.0;
                        nnz++;
                    }
                }
            }
        }
    }
    w.row_ptr[NDOF] = nnz;

    // 3. Assemble P1 stiffness matrix and load vector across all 2*(NX-1)*(NY-1) triangles
    for (int j = 0; j < NY - 1; j++) {
        for (int i = 0; i < NX - 1; i++) {
            int n00 = j * NX + i;
            int n10 = j * NX + (i + 1);
            int n01 = (j + 1) * NX + i;
            int n11 = (j + 1) * NX + (i + 1);
            assemble_triangle(w, n00, n10, n11);
            assemble_triangle(w, n00, n11, n01);
        }
    }

    // Extract Jacobi preconditioner
    for (int i = 0; i < NDOF; i++) {
        double diag = 1.0;
        for (int k = w.row_ptr[i]; k < w.row_ptr[i + 1]; k++) {
            if (w.col_idx[k] == i) {
                diag = w.val[k];
                break;
            }
        }
        w.diag_inv[i] = 1.0 / diag;
    }

    // 4. Solve K u = rhs via Preconditioned Conjugate Gradient
    for (int i = 0; i < NDOF; i++) {
        w.r[i] = w.rhs[i];
        w.z[i] = w.diag_inv[i] * w.r[i];
        w.p[i] = w.z[i];
    }

    double rhs_norm = math_util::sqrt_d(simd_dot(&w.rhs[0], &w.rhs[0], NDOF));
    double rz_old = simd_dot(&w.r[0], &w.z[0], NDOF);
    int iters = 0;

    for (int iter = 0; iter < 400; iter++) {
        iters = iter + 1;
        spmv_csr(w, &w.p[0], &w.ap[0]);
        double pap = simd_dot(&w.p[0], &w.ap[0], NDOF);
        if (pap <= 1e-30) break;
        double alpha = rz_old / pap;

        simd_axpy(&w.u[0], &w.p[0], alpha, NDOF);
        simd_axpy(&w.r[0], &w.ap[0], -alpha, NDOF);

        double r_norm = math_util::sqrt_d(simd_dot(&w.r[0], &w.r[0], NDOF));
        if (r_norm < 1e-10 * rhs_norm) break;

        for (int i = 0; i < NDOF; i += 2) {
            double[<2>] vd = { w.diag_inv[i], w.diag_inv[i + 1] };
            double[<2>] vr = { w.r[i], w.r[i + 1] };
            double[<2>] vz = vd * vr;
            w.z[i] = vz[0];
            w.z[i + 1] = vz[1];
        }
        double rz_new = simd_dot(&w.r[0], &w.z[0], NDOF);
        double beta = rz_new / rz_old;
        double[<2>] vb = { beta, beta };
        for (int i = 0; i < NDOF; i += 2) {
            double[<2>] vz = { w.z[i], w.z[i + 1] };
            double[<2>] vp = { w.p[i], w.p[i + 1] };
            double[<2>] np = vz + vb * vp;
            w.p[i] = np[0];
            w.p[i + 1] = np[1];
        }
        rz_old = rz_new;
    }

    // Verify final residual directly via SpMV
    spmv_csr(w, &w.u[0], &w.ap[0]);
    double err2 = 0.0;
    double u_energy = 0.0;
    for (int i = 0; i < NDOF; i++) {
        double d = w.ap[i] - w.rhs[i];
        err2 += d * d;
        u_energy += w.u[i] * w.rhs[i];
    }
    double rel_res = math_util::sqrt_d(err2) / rhs_norm;
    if (rel_res > 1e-8) return 0xDEAD000100000000UL;

    ulong h = math_util::fnv1a_init();
    h = math_util::fnv1a_u64(h, (ulong)nnz);
    h = math_util::fnv1a_u64(h, (ulong)iters);
    h = math_util::fnv1a_quant(h, u_energy, 1e9);
    for (int i = 0; i < NDOF; i += 4) {
        h = math_util::fnv1a_quant(h, w.u[i], 1e8);
    }
    return h;
}
