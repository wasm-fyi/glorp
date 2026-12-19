module fem_assemble;

import math_pure;
import mesh_2d;

@nogc nothrow:

enum int MAX_NNZ = 16000;

struct CsrSystem {
    int n;
    int nnz;
    int[MAX_NODES + 1] row_ptr;
    int[MAX_NNZ] col_idx;
    double[MAX_NNZ] val = 0.0;
    double[MAX_NODES] diag = 0.0;
    double[MAX_NODES] rhs = 0.0;
    double[MAX_NODES] bc_val = 0.0;
    ubyte[MAX_NODES] is_bc;
}

private double diffusivityK(double x, double y, int mode) {
    if (mode == 0) {
        return 1.0 + 0.35 * sinD(PI * x) * cosD(PI * y);
    }
    return 1.0 + 0.25 * (x * x + y * y);
}

private double sourceTermF(double x, double y, int mode) {
    if (mode == 0) {
        return 2.0 + 1.5 * cosD(2.0 * PI * x) * sinD(2.0 * PI * y);
    }
    return 2.0 * PI * PI * sinD(PI * x) * sinD(PI * y) + 0.5 * y;
}

void buildCsrSparsity(const Mesh2D* m, CsrSystem* sys) {
    int n = m.num_nodes;
    sys.n = n;

    // Temporary adjacency list (max degree <= 12 on perturbed triangular grid)
    __gshared int[16][MAX_NODES] adj;
    __gshared int[MAX_NODES] deg;
    for (int i = 0; i < n; i++) {
        deg[i] = 1;
        adj[i][0] = i; // diagonal entry
    }

    int[4] tri;
    for (int e = 0; e < m.num_tris; e++) {
        fem_slab_load_tri(e, tri.ptr);
        for (int a = 0; a < 3; a++) {
            int u = tri[a];
            for (int b = 0; b < 3; b++) {
                int v = tri[b];
                bool found = false;
                for (int k = 0; k < deg[u]; k++) {
                    if (adj[u][k] == v) { found = true; break; }
                }
                if (!found && deg[u] < 16) {
                    adj[u][deg[u]++] = v;
                }
            }
        }
    }

    // Sort adjacency row and flatten into CSR
    int pos = 0;
    for (int i = 0; i < n; i++) {
        int d = deg[i];
        for (int a = 1; a < d; a++) {
            int key = adj[i][a];
            int b = a - 1;
            while (b >= 0 && adj[i][b] > key) {
                adj[i][b + 1] = adj[i][b];
                b--;
            }
            adj[i][b + 1] = key;
        }
        sys.row_ptr[i] = pos;
        for (int k = 0; k < d; k++) {
            sys.col_idx[pos] = adj[i][k];
            sys.val[pos] = 0.0;
            pos++;
        }
        sys.rhs[i] = 0.0;
        sys.diag[i] = 1.0;
    }
    sys.row_ptr[n] = pos;
    sys.nnz = pos;
}

private int findCsrIndex(const CsrSystem* sys, int row, int col) {
    int lo = sys.row_ptr[row];
    int hi = sys.row_ptr[row + 1] - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        int c = sys.col_idx[mid];
        if (c == col) return mid;
        if (c < col) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

void assemblePoissonP1(const Mesh2D* m, CsrSystem* sys, int mode) {
    buildCsrSparsity(m, sys);

    double[3] node_buf;
    for (int i = 0; i < m.num_nodes; i++) {
        int bc = fem_slab_load_node(i, node_buf.ptr);
        sys.is_bc[i] = cast(ubyte)bc;
        sys.bc_val[i] = node_buf[2];
    }

    int[4] tri;
    double[3][3] xy;
    for (int e = 0; e < m.num_tris; e++) {
        fem_slab_load_tri(e, tri.ptr);
        for (int a = 0; a < 3; a++) {
            fem_slab_load_node(tri[a], node_buf.ptr);
            xy[a][0] = node_buf[0];
            xy[a][1] = node_buf[1];
        }

        double x0 = xy[0][0], y0 = xy[0][1];
        double x1 = xy[1][0], y1 = xy[1][1];
        double x2 = xy[2][0], y2 = xy[2][1];

        double detJ = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
        double area = 0.5 * absD(detJ);
        if (area < 1e-14) continue;

        double[3] b = [ y1 - y2, y2 - y0, y0 - y1 ];
        double[3] c = [ x2 - x1, x0 - x2, x1 - x0 ];

        double xm = (x0 + x1 + x2) / 3.0;
        double ym = (y0 + y1 + y2) / 3.0;
        double k_eff = diffusivityK(xm, ym, mode);
        double scale = k_eff / (4.0 * area);

        // 3-point midpoint edge quadrature for load vector (exact for quadratic f!)
        double[3] f_loc = [ 0.0, 0.0, 0.0 ];
        double[2][3] mid_pts = [
            [ 0.5 * (x0 + x1), 0.5 * (y0 + y1) ],
            [ 0.5 * (x1 + x2), 0.5 * (y1 + y2) ],
            [ 0.5 * (x2 + x0), 0.5 * (y2 + y0) ]
        ];
        double[3][3] phi_mid = [
            [ 0.5, 0.5, 0.0 ],
            [ 0.0, 0.5, 0.5 ],
            [ 0.5, 0.0, 0.5 ]
        ];
        for (int q = 0; q < 3; q++) {
            double fq = sourceTermF(mid_pts[q][0], mid_pts[q][1], mode) * (area / 3.0);
            for (int a = 0; a < 3; a++) {
                f_loc[a] += fq * phi_mid[q][a];
            }
        }

        for (int a = 0; a < 3; a++) {
            int row = tri[a];
            sys.rhs[row] += f_loc[a];
            for (int col_i = 0; col_i < 3; col_i++) {
                int col = tri[col_i];
                double ke = scale * (b[a] * b[col_i] + c[a] * c[col_i]);
                int idx = findCsrIndex(sys, row, col);
                if (idx >= 0) sys.val[idx] += ke;
            }
        }
    }

    // Symmetric Dirichlet boundary condition enforcement
    for (int i = 0; i < sys.n; i++) {
        if (sys.is_bc[i] != 0) {
            int rs = sys.row_ptr[i];
            int re = sys.row_ptr[i + 1];
            for (int k = rs; k < re; k++) {
                int j = sys.col_idx[k];
                sys.val[k] = (j == i) ? 1.0 : 0.0;
            }
            sys.rhs[i] = sys.bc_val[i];
        } else {
            int rs = sys.row_ptr[i];
            int re = sys.row_ptr[i + 1];
            for (int k = rs; k < re; k++) {
                int j = sys.col_idx[k];
                if (sys.is_bc[j] != 0) {
                    sys.rhs[i] -= sys.val[k] * sys.bc_val[j];
                    sys.val[k] = 0.0;
                }
            }
        }
    }

    // Extract diagonal for Jacobi/SSOR preconditioning
    for (int i = 0; i < sys.n; i++) {
        int idx = findCsrIndex(sys, i, i);
        sys.diag[i] = (idx >= 0 && absD(sys.val[idx]) > 1e-14) ? sys.val[idx] : 1.0;
    }
}
