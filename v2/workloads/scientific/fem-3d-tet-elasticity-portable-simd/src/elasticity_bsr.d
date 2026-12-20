module elasticity_bsr;

import math_pure;
import tet_mesh;

@nogc nothrow:

enum int MAX_BSR_BLOCKS = 9600; // max 3x3 block entries

struct BsrMatrix {
    int n_nodes;
    int nnzb;
    int[MAX_NODES3D + 1] row_ptr;
    int[MAX_BSR_BLOCKS] col_idx;
    int[MAX_NODES3D] diag_idx;
    double[3][3][MAX_BSR_BLOCKS] blocks = 0.0;
    double[MAX_NODES3D * 3] rhs = 0.0;
    double[6][6] D_const = 0.0; // 6x6 Voigt constitutive matrix
}

private void buildVoigtD(double E, double nu, ref double[6][6] D) {
    for (int i = 0; i < 6; i++)
        for (int j = 0; j < 6; j++)
            D[i][j] = 0.0;

    double lam = (E * nu) / ((1.0 + nu) * (1.0 - 2.0 * nu));
    double mu  = E / (2.0 * (1.0 + nu));
    double c11 = lam + 2.0 * mu;

    D[0][0] = c11; D[0][1] = lam; D[0][2] = lam;
    D[1][0] = lam; D[1][1] = c11; D[1][2] = lam;
    D[2][0] = lam; D[2][1] = lam; D[2][2] = c11;
    D[3][3] = mu;
    D[4][4] = mu;
    D[5][5] = mu;
}

void buildBsrSparsity(const TetMesh* m, BsrMatrix* bsr) {
    int n = m.num_nodes;
    bsr.n_nodes = n;

    __gshared int[24][MAX_NODES3D] adj;
    __gshared int[MAX_NODES3D] deg;
    for (int i = 0; i < n; i++) {
        deg[i] = 1;
        adj[i][0] = i;
    }

    for (int e = 0; e < m.num_tets; e++) {
        for (int a = 0; a < 4; a++) {
            int u = m.tets[e][a];
            for (int b = 0; b < 4; b++) {
                int v = m.tets[e][b];
                bool found = false;
                for (int k = 0; k < deg[u]; k++) {
                    if (adj[u][k] == v) { found = true; break; }
                }
                if (!found && deg[u] < 24) {
                    adj[u][deg[u]++] = v;
                }
            }
        }
    }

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
        bsr.row_ptr[i] = pos;
        for (int k = 0; k < d; k++) {
            int col = adj[i][k];
            bsr.col_idx[pos] = col;
            if (col == i) bsr.diag_idx[i] = pos;
            for (int r = 0; r < 3; r++)
                for (int c = 0; c < 3; c++)
                    bsr.blocks[pos][r][c] = 0.0;
            pos++;
        }
        for (int c = 0; c < 3; c++) bsr.rhs[i * 3 + c] = 0.0;
    }
    bsr.row_ptr[n] = pos;
    bsr.nnzb = pos;
}

int findBsrBlock(const BsrMatrix* bsr, int row, int col) {
    int lo = bsr.row_ptr[row];
    int hi = bsr.row_ptr[row + 1] - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        int c = bsr.col_idx[mid];
        if (c == col) return mid;
        if (c < col) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

// Computes 3D P1 tetrahedral shape gradients & volume
double tetShapeGrads(const TetMesh* m, int tet_idx, ref double[3][4] grad_phi) {
    double[3][4] p;
    for (int a = 0; a < 4; a++) {
        int v = m.tets[tet_idx][a];
        p[a][0] = m.coords[v][0];
        p[a][1] = m.coords[v][1];
        p[a][2] = m.coords[v][2];
    }

    // Edge vectors from vertex 0
    double e1x = p[1][0] - p[0][0], e1y = p[1][1] - p[0][1], e1z = p[1][2] - p[0][2];
    double e2x = p[2][0] - p[0][0], e2y = p[2][1] - p[0][1], e2z = p[2][2] - p[0][2];
    double e3x = p[3][0] - p[0][0], e3y = p[3][1] - p[0][1], e3z = p[3][2] - p[0][2];

    // det6 = e1 . (e2 x e3)
    double c23x = e2y * e3z - e2z * e3y;
    double c23y = e2z * e3x - e2x * e3z;
    double c23z = e2x * e3y - e2y * e3x;
    double det6 = e1x * c23x + e1y * c23y + e1z * c23z;
    double vol = absD(det6) / 6.0;
    if (absD(det6) < 1e-18) return 0.0;
    double inv_det = 1.0 / det6;

    // Outward face normals / 6*V give shape gradients:
    // grad(phi_a) = (opposite face normal) / det6
    // For a=1: (p2-p0) x (p3-p0) / det6
    grad_phi[1][0] = c23x * inv_det;
    grad_phi[1][1] = c23y * inv_det;
    grad_phi[1][2] = c23z * inv_det;

    // For a=2: (p3-p0) x (p1-p0) / det6
    grad_phi[2][0] = (e3y * e1z - e3z * e1y) * inv_det;
    grad_phi[2][1] = (e3z * e1x - e3x * e1z) * inv_det;
    grad_phi[2][2] = (e3x * e1y - e3y * e1x) * inv_det;

    // For a=3: (p1-p0) x (p2-p0) / det6
    grad_phi[3][0] = (e1y * e2z - e1z * e2y) * inv_det;
    grad_phi[3][1] = (e1z * e2x - e1x * e2z) * inv_det;
    grad_phi[3][2] = (e1x * e2y - e1y * e2x) * inv_det;

    // Sum of shape functions = 1 => sum of gradients = 0
    grad_phi[0][0] = -(grad_phi[1][0] + grad_phi[2][0] + grad_phi[3][0]);
    grad_phi[0][1] = -(grad_phi[1][1] + grad_phi[2][1] + grad_phi[3][1]);
    grad_phi[0][2] = -(grad_phi[1][2] + grad_phi[2][2] + grad_phi[3][2]);

    return vol;
}

void buildVoigtB(const ref double[3][4] g, ref double[12][6] B) {
    for (int r = 0; r < 6; r++)
        for (int c = 0; c < 12; c++)
            B[r][c] = 0.0;

    for (int a = 0; a < 4; a++) {
        int c0 = a * 3;
        double gx = g[a][0], gy = g[a][1], gz = g[a][2];
        B[0][c0 + 0] = gx;
        B[1][c0 + 1] = gy;
        B[2][c0 + 2] = gz;
        B[3][c0 + 1] = gz; B[3][c0 + 2] = gy;
        B[4][c0 + 0] = gz; B[4][c0 + 2] = gx;
        B[5][c0 + 0] = gy; B[5][c0 + 1] = gx;
    }
}

void assembleElasticityBsr(const TetMesh* m, BsrMatrix* bsr, double E, double nu, int load_case) {
    buildBsrSparsity(m, bsr);
    buildVoigtD(E, nu, bsr.D_const);

    double[3][4] gphi;
    double[12][6] B;
    double[12][6] DB;

    for (int e = 0; e < m.num_tets; e++) {
        double vol = tetShapeGrads(m, e, gphi);
        if (vol <= 0.0) continue;

        buildVoigtB(gphi, B);

        // DB = D * B (6x12)
        for (int r = 0; r < 6; r++) {
            for (int c = 0; c < 12; c++) {
                double s = 0.0;
                for (int k = 0; k < 6; k++) s += bsr.D_const[r][k] * B[k][c];
                DB[r][c] = s;
            }
        }

        // Scatter 12x12 Ke = vol * B^T * DB into 4x4 node blocks of 3x3
        for (int a = 0; a < 4; a++) {
            int row_node = m.tets[e][a];
            // Self-weight body force in -z (gravity)
            bsr.rhs[row_node * 3 + 2] -= 0.25 * vol * 0.08;

            for (int b = 0; b < 4; b++) {
                int col_node = m.tets[e][b];
                int blk_idx = findBsrBlock(bsr, row_node, col_node);
                if (blk_idx < 0) continue;

                for (int r = 0; r < 3; r++) {
                    int br = a * 3 + r;
                    for (int c = 0; c < 3; c++) {
                        int bc = b * 3 + c;
                        double s = 0.0;
                        for (int k = 0; k < 6; k++) s += B[k][br] * DB[k][bc];
                        bsr.blocks[blk_idx][r][c] += vol * s;
                    }
                }
            }
        }
    }

    // Apply tip shear + torsion traction on loaded face (x == length_x)
    for (int i = 0; i < m.num_nodes; i++) {
        if (m.is_loaded[i] != 0) {
            double y = m.coords[i][1];
            double z = m.coords[i][2];
            if (load_case == 0) {
                // Bending + torsion shear load
                bsr.rhs[i * 3 + 0] += 0.0;
                bsr.rhs[i * 3 + 1] += -0.45 - 0.8 * z;
                bsr.rhs[i * 3 + 2] += -0.20 + 0.8 * y;
            } else {
                // Axial compression + transverse shear
                bsr.rhs[i * 3 + 0] += -1.20;
                bsr.rhs[i * 3 + 1] += -0.35;
                bsr.rhs[i * 3 + 2] +=  0.25 * y;
            }
        }
    }

    // Enforce clamped Dirichlet BCs (u = 0 on x == 0) symmetrically on BSR blocks
    for (int i = 0; i < bsr.n_nodes; i++) {
        int rs = bsr.row_ptr[i];
        int re = bsr.row_ptr[i + 1];
        if (m.is_clamped[i] != 0) {
            for (int k = rs; k < re; k++) {
                int j = bsr.col_idx[k];
                for (int r = 0; r < 3; r++) {
                    for (int c = 0; c < 3; c++) {
                        bsr.blocks[k][r][c] = (j == i && r == c) ? 1.0 : 0.0;
                    }
                }
            }
            bsr.rhs[i * 3 + 0] = 0.0;
            bsr.rhs[i * 3 + 1] = 0.0;
            bsr.rhs[i * 3 + 2] = 0.0;
        } else {
            for (int k = rs; k < re; k++) {
                int j = bsr.col_idx[k];
                if (m.is_clamped[j] != 0) {
                    for (int r = 0; r < 3; r++)
                        for (int c = 0; c < 3; c++)
                            bsr.blocks[k][r][c] = 0.0;
                }
            }
        }
    }
}
