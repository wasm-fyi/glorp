module mesh;

import types;
import local_lu;

private double diffCoeffX(double x, double y) {
    /* Anisotropic + jump coefficient across center channel */
    double jump = (x > 0.35 && x < 0.65 && y > 0.35 && y < 0.65) ? 8.0 : 1.0;
    return jump * (1.0 + 0.4 * sin(6.283185307179586 * x) * cos(3.141592653589793 * y));
}

private double diffCoeffY(double x, double y) {
    double jump = (x > 0.35 && x < 0.65 && y > 0.35 && y < 0.65) ? 2.5 : 0.3;
    return jump * (1.0 + 0.3 * cos(3.141592653589793 * x));
}

CsrMatrix buildPdeMeshCsr(int nx, int ny, double* rhs) {
    int n = nx * ny;
    CsrMatrix A;
    A.n = n;
    A.row_ptr = cast(int*)glorp_malloc(cast(size_t)(n + 1) * int.sizeof);
    A.col_idx = cast(int*)glorp_malloc(cast(size_t)(n * 5) * int.sizeof);
    A.vals    = cast(double*)glorp_malloc(cast(size_t)(n * 5) * double.sizeof);

    double hx = 1.0 / cast(double)(nx + 1);
    double hy = 1.0 / cast(double)(ny + 1);
    double inv_hx2 = 1.0 / (hx * hx);
    double inv_hy2 = 1.0 / (hy * hy);
    double scale = hx * hy;

    int pos = 0;
    A.row_ptr[0] = 0;
    for (int iy = 0; iy < ny; iy++) {
        double y = cast(double)(iy + 1) * hy;
        for (int ix = 0; ix < nx; ix++) {
            double x = cast(double)(ix + 1) * hx;
            int row = iy * nx + ix;

            double kx_w = diffCoeffX(x - 0.5 * hx, y) * inv_hx2 * scale;
            double kx_e = diffCoeffX(x + 0.5 * hx, y) * inv_hx2 * scale;
            double ky_s = diffCoeffY(x, y - 0.5 * hy) * inv_hy2 * scale;
            double ky_n = diffCoeffY(x, y + 0.5 * hy) * inv_hy2 * scale;
            double react = (1.5 + 0.8 * x * y) * scale;

            if (iy > 0) {
                A.col_idx[pos] = row - nx;
                A.vals[pos++] = -ky_s;
            }
            if (ix > 0) {
                A.col_idx[pos] = row - 1;
                A.vals[pos++] = -kx_w;
            }
            A.col_idx[pos] = row;
            A.vals[pos++] = kx_w + kx_e + ky_s + ky_n + react;
            if (ix + 1 < nx) {
                A.col_idx[pos] = row + 1;
                A.vals[pos++] = -kx_e;
            }
            if (iy + 1 < ny) {
                A.col_idx[pos] = row + nx;
                A.vals[pos++] = -ky_n;
            }
            A.row_ptr[row + 1] = pos;

            rhs[row] = (sin(3.141592653589793 * x) * sin(6.283185307179586 * y)
                        + 0.4 * exp(-12.0 * ((x - 0.5) * (x - 0.5) + (y - 0.5) * (y - 0.5)))) * scale;
        }
    }
    A.nnz = pos;
    return A;
}

SubdomainBlock* buildOverlappingSubdomains(const ref CsrMatrix A, int nx, int ny,
                                           int px, int py, int overlap, int* out_num_doms) {
    int num_doms = px * py;
    *out_num_doms = num_doms;
    SubdomainBlock* doms = cast(SubdomainBlock*)glorp_malloc(cast(size_t)num_doms * SubdomainBlock.sizeof);

    int* g2l = cast(int*)glorp_malloc(cast(size_t)A.n * int.sizeof);

    int cx_step = nx / px;
    int cy_step = ny / py;

    for (int sy = 0; sy < py; sy++) {
        for (int sx = 0; sx < px; sx++) {
            int id = sy * px + sx;
            int core_x0 = sx * cx_step;
            int core_x1 = (sx + 1 == px) ? nx : (sx + 1) * cx_step;
            int core_y0 = sy * cy_step;
            int core_y1 = (sy + 1 == py) ? ny : (sy + 1) * cy_step;

            int ov_x0 = (core_x0 - overlap > 0) ? (core_x0 - overlap) : 0;
            int ov_x1 = (core_x1 + overlap < nx) ? (core_x1 + overlap) : nx;
            int ov_y0 = (core_y0 - overlap > 0) ? (core_y0 - overlap) : 0;
            int ov_y1 = (core_y1 + overlap < ny) ? (core_y1 + overlap) : ny;

            int ln = (ov_x1 - ov_x0) * (ov_y1 - ov_y0);

            for (int g = 0; g < A.n; g++) g2l[g] = -1;

            SubdomainBlock* d = &doms[id];
            d.id = id;
            d.color = (sx & 1) + 2 * (sy & 1);
            d.local_n = ln;
            d.global_nodes = cast(int*)glorp_malloc(cast(size_t)ln * int.sizeof);
            d.ras_weights  = cast(double*)glorp_malloc(cast(size_t)ln * double.sizeof);

            int idx = 0;
            for (int iy = ov_y0; iy < ov_y1; iy++) {
                for (int ix = ov_x0; ix < ov_x1; ix++) {
                    int g = iy * nx + ix;
                    g2l[g] = idx;
                    d.global_nodes[idx] = g;
                    bool in_core = (ix >= core_x0 && ix < core_x1 && iy >= core_y0 && iy < core_y1);
                    d.ras_weights[idx] = in_core ? 1.0 : 0.0;
                    idx++;
                }
            }

            /* Extract overlapping local CSR block and dense LU matrix */
            d.local_csr.n = ln;
            d.local_csr.row_ptr = cast(int*)glorp_malloc(cast(size_t)(ln + 1) * int.sizeof);
            d.local_csr.col_idx = cast(int*)glorp_malloc(cast(size_t)(ln * 5) * int.sizeof);
            d.local_csr.vals    = cast(double*)glorp_malloc(cast(size_t)(ln * 5) * double.sizeof);
            d.lu      = cast(double*)glorp_calloc(cast(size_t)(ln * ln), double.sizeof);
            d.piv     = cast(int*)glorp_malloc(cast(size_t)ln * int.sizeof);
            d.rhs_buf = cast(double*)glorp_malloc(cast(size_t)ln * double.sizeof);
            d.sol_buf = cast(double*)glorp_malloc(cast(size_t)ln * double.sizeof);

            int lpos = 0;
            d.local_csr.row_ptr[0] = 0;
            for (int li = 0; li < ln; li++) {
                int gi = d.global_nodes[li];
                for (int p = A.row_ptr[gi]; p < A.row_ptr[gi + 1]; p++) {
                    int gj = A.col_idx[p];
                    int lj = g2l[gj];
                    if (lj >= 0) {
                        double v = A.vals[p];
                        d.local_csr.col_idx[lpos] = lj;
                        d.local_csr.vals[lpos++] = v;
                        d.lu[cast(size_t)li * ln + lj] = v;
                    }
                }
                d.local_csr.row_ptr[li + 1] = lpos;
            }
            d.local_csr.nnz = lpos;

            denseLuFactor(ln, d.lu, d.piv);
        }
    }

    glorp_free(g2l);
    return doms;
}
