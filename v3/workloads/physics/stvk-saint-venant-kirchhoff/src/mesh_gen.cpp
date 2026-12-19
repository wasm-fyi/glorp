#include "stvk.hpp"
#include "meshoptimizer.h"
#include "xxhash.h"
#include <string.h>

static void build_csr_graph(ShellMesh* m) {
    int nn = m->num_nodes;
    // Count upper bound of adjacency per node: each tet touches 4 nodes -> up to 3 neighbors per tet
    int* deg_cap = (int*)glorp_calloc((size_t)nn, sizeof(int));
    for (int e = 0; e < m->num_tets; e++) {
        for (int a = 0; a < 4; a++) {
            deg_cap[m->tets[e].n[a]] += 4;
        }
    }
    int** adj = (int**)glorp_malloc((size_t)nn * sizeof(int*));
    int* adj_len = (int*)glorp_calloc((size_t)nn, sizeof(int));
    for (int i = 0; i < nn; i++) {
        adj[i] = (int*)glorp_malloc((size_t)(deg_cap[i] + 1) * sizeof(int));
    }

    auto insert_unique = [&](int r, int c) {
        int len = adj_len[r];
        for (int k = 0; k < len; k++) {
            if (adj[r][k] == c) return;
        }
        adj[r][len] = c;
        adj_len[r] = len + 1;
    };

    for (int i = 0; i < nn; i++) insert_unique(i, i);
    for (int e = 0; e < m->num_tets; e++) {
        for (int a = 0; a < 4; a++) {
            for (int b = 0; b < 4; b++) {
                insert_unique(m->tets[e].n[a], m->tets[e].n[b]);
            }
        }
    }

    m->csr_row_ptr = (int*)glorp_malloc((size_t)(nn + 1) * sizeof(int));
    int nnz = 0;
    for (int i = 0; i < nn; i++) {
        m->csr_row_ptr[i] = nnz;
        // Insertion sort column indices
        int len = adj_len[i];
        for (int a = 1; a < len; a++) {
            int key = adj[i][a];
            int b = a - 1;
            while (b >= 0 && adj[i][b] > key) {
                adj[i][b + 1] = adj[i][b];
                b--;
            }
            adj[i][b + 1] = key;
        }
        nnz += len;
    }
    m->csr_row_ptr[nn] = nnz;
    m->csr_nnz = nnz;
    m->csr_col_idx = (int*)glorp_malloc((size_t)nnz * sizeof(int));
    m->diag_blk_idx = (int*)glorp_malloc((size_t)nn * sizeof(int));

    for (int i = 0; i < nn; i++) {
        int off = m->csr_row_ptr[i];
        for (int k = 0; k < adj_len[i]; k++) {
            int c = adj[i][k];
            m->csr_col_idx[off + k] = c;
            if (c == i) m->diag_blk_idx[i] = off + k;
        }
    }
}

static void add_prism_tets(
    ShellMesh* m,
    int& tet_idx,
    int a0, int b0, int c0,
    int a1, int b1, int c1,
    Vec3 fiber_dir
) {
    // Kuhn-style 3-tet decomposition of triangular prism (a0,b0,c0)-(a1,b1,c1)
    int quads[3][4] = {
        {a0, b0, c0, c1},
        {a0, b0, c1, b1},
        {a0, b1, c1, a1}
    };
    for (int k = 0; k < 3; k++) {
        int n0 = quads[k][0], n1 = quads[k][1], n2 = quads[k][2], n3 = quads[k][3];
        Vec3 p0 = m->rest_pos[n0];
        Vec3 e1 = m->rest_pos[n1] - p0;
        Vec3 e2 = m->rest_pos[n2] - p0;
        Vec3 e3 = m->rest_pos[n3] - p0;
        double det = e1.dot(e2.cross(e3));
        if (det < 0.0) {
            int tmp = n2; n2 = n3; n3 = tmp;
            e2 = m->rest_pos[n2] - p0;
            e3 = m->rest_pos[n3] - p0;
            det = e1.dot(e2.cross(e3));
        }
        Mat3 dm{};
        dm.m[0][0] = e1.x; dm.m[0][1] = e2.x; dm.m[0][2] = e3.x;
        dm.m[1][0] = e1.y; dm.m[1][1] = e2.y; dm.m[1][2] = e3.y;
        dm.m[2][0] = e1.z; dm.m[2][1] = e2.z; dm.m[2][2] = e3.z;

        TetElement& el = m->tets[tet_idx++];
        el.n[0] = n0; el.n[1] = n1; el.n[2] = n2; el.n[3] = n3;
        el.dm_inv = dm.inverse();
        el.rest_vol = det / 6.0;
        el.fiber_dir = fiber_dir;
    }
}

static uint64_t optimize_surface_with_meshoptimizer(ShellMesh* m, int nu, int nv) {
    int surf_tris = 2 * nu * nv;
    size_t idx_count = (size_t)surf_tris * 3;
    uint32_t* indices = (uint32_t*)glorp_malloc(idx_count * sizeof(uint32_t));
    size_t p = 0;
    int stride = nv + 1;
    for (int iu = 0; iu < nu; iu++) {
        for (int iv = 0; iv < nv; iv++) {
            uint32_t i00 = (uint32_t)(iu * stride + iv);
            uint32_t i10 = (uint32_t)((iu + 1) * stride + iv);
            uint32_t i01 = (uint32_t)(iu * stride + iv + 1);
            uint32_t i11 = (uint32_t)((iu + 1) * stride + iv + 1);
            indices[p++] = i00; indices[p++] = i10; indices[p++] = i11;
            indices[p++] = i00; indices[p++] = i11; indices[p++] = i01;
        }
    }
    uint32_t* opt_indices = (uint32_t*)glorp_malloc(idx_count * sizeof(uint32_t));
    meshopt_optimizeVertexCache(opt_indices, indices, idx_count, (size_t)m->num_nodes);
    uint32_t* remap = (uint32_t*)glorp_malloc((size_t)m->num_nodes * sizeof(uint32_t));
    size_t unique_v = meshopt_optimizeVertexFetchRemap(remap, opt_indices, idx_count, (size_t)m->num_nodes);

    uint64_t h = XXH64(opt_indices, idx_count * sizeof(uint32_t), 0x576b0001ULL);
    h = XXH64(remap, unique_v * sizeof(uint32_t), h);
    return h;
}

ShellMesh* build_cylindrical_shell(int nu, int nv) {
    int layer_nodes = (nu + 1) * (nv + 1);
    int nn = 2 * layer_nodes;
    int nt = nu * nv * 2 * 3; // 2 triangles per quad * 3 tets per prism

    ShellMesh* m = (ShellMesh*)glorp_malloc(sizeof(ShellMesh));
    m->num_nodes = nn;
    m->num_tets = nt;
    m->rest_pos = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    m->pos = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    m->ext_force = (Vec3*)glorp_calloc((size_t)nn, sizeof(Vec3));
    m->fixed = (uint8_t*)glorp_calloc((size_t)nn, sizeof(uint8_t));
    m->tets = (TetElement*)glorp_malloc((size_t)nt * sizeof(TetElement));

    double R = 1.4;
    double thickness = 0.085;
    double width = 1.8;
    double arc = 1.75; // radians arch span

    for (int layer = 0; layer < 2; layer++) {
        double r_cur = R + (layer == 0 ? -0.5 * thickness : 0.5 * thickness);
        for (int iu = 0; iu <= nu; iu++) {
            double u = (double)iu / (double)nu;
            double theta = -0.5 * arc + u * arc;
            double st = sin(theta);
            double ct = cos(theta);
            for (int iv = 0; iv <= nv; iv++) {
                double v = (double)iv / (double)nv;
                double z = (v - 0.5) * width;
                int id = layer * layer_nodes + iu * (nv + 1) + iv;
                Vec3 p = {r_cur * st, r_cur * ct - 0.9, z};
                m->rest_pos[id] = p;
                m->pos[id] = p;
                if (iu == 0 || iu == nu) {
                    m->fixed[id] = 1;
                } else {
                    // Transverse gravity + inward shell pressure + asymmetric torsion
                    double crown = 1.0 - 0.5 * fabs(u - 0.5);
                    m->ext_force[id] = {
                        0.08 * (v - 0.5) * crown,
                        -1.65 * crown,
                        0.12 * sin(3.14159265 * u)
                    };
                }
            }
        }
    }

    int tet_idx = 0;
    for (int iu = 0; iu < nu; iu++) {
        for (int iv = 0; iv < nv; iv++) {
            int a0 = iu * (nv + 1) + iv;
            int b0 = (iu + 1) * (nv + 1) + iv;
            int c0 = (iu + 1) * (nv + 1) + iv + 1;
            int d0 = iu * (nv + 1) + iv + 1;
            int a1 = a0 + layer_nodes;
            int b1 = b0 + layer_nodes;
            int c1 = c0 + layer_nodes;
            int d1 = d0 + layer_nodes;

            Vec3 fib = (m->rest_pos[b0] - m->rest_pos[a0]);
            double fn = fib.norm();
            fib = (fn > 1e-12) ? fib * (1.0 / fn) : Vec3{1, 0, 0};

            add_prism_tets(m, tet_idx, a0, b0, c0, a1, b1, c1, fib);
            add_prism_tets(m, tet_idx, a0, c0, d0, a1, c1, d1, fib);
        }
    }

    m->surf_vcache_hash = optimize_surface_with_meshoptimizer(m, nu, nv);
    build_csr_graph(m);
    return m;
}

ShellMesh* build_hypar_membrane(int nu, int nv) {
    int layer_nodes = (nu + 1) * (nv + 1);
    int nn = 2 * layer_nodes;
    int nt = nu * nv * 2 * 3;

    ShellMesh* m = (ShellMesh*)glorp_malloc(sizeof(ShellMesh));
    m->num_nodes = nn;
    m->num_tets = nt;
    m->rest_pos = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    m->pos = (Vec3*)glorp_malloc((size_t)nn * sizeof(Vec3));
    m->ext_force = (Vec3*)glorp_calloc((size_t)nn, sizeof(Vec3));
    m->fixed = (uint8_t*)glorp_calloc((size_t)nn, sizeof(uint8_t));
    m->tets = (TetElement*)glorp_malloc((size_t)nt * sizeof(TetElement));

    double half_span = 1.1;
    double thickness = 0.055;

    for (int layer = 0; layer < 2; layer++) {
        double off_y = (layer == 0 ? -0.5 * thickness : 0.5 * thickness);
        for (int iu = 0; iu <= nu; iu++) {
            double x = ((double)iu / (double)nu * 2.0 - 1.0) * half_span;
            for (int iv = 0; iv <= nv; iv++) {
                double z = ((double)iv / (double)nv * 2.0 - 1.0) * half_span;
                double y = 0.35 * (x * x - z * z) + off_y;
                int id = layer * layer_nodes + iu * (nv + 1) + iv;
                m->rest_pos[id] = {x, y, z};
                m->pos[id] = {x, y, z};
                // Clamp the four corners of the hyperbolic paraboloid membrane
                if ((iu == 0 || iu == nu) && (iv == 0 || iv == nv)) {
                    m->fixed[id] = 1;
                } else {
                    double r2 = x * x + z * z;
                    m->ext_force[id] = {0.06 * x, -1.35 * exp(-0.4 * r2), -0.05 * z};
                }
            }
        }
    }

    int tet_idx = 0;
    for (int iu = 0; iu < nu; iu++) {
        for (int iv = 0; iv < nv; iv++) {
            int a0 = iu * (nv + 1) + iv;
            int b0 = (iu + 1) * (nv + 1) + iv;
            int c0 = (iu + 1) * (nv + 1) + iv + 1;
            int d0 = iu * (nv + 1) + iv + 1;
            int a1 = a0 + layer_nodes;
            int b1 = b0 + layer_nodes;
            int c1 = c0 + layer_nodes;
            int d1 = d0 + layer_nodes;

            Vec3 fib = {0.70710678, 0.0, 0.70710678};
            add_prism_tets(m, tet_idx, a0, b0, c0, a1, b1, c1, fib);
            add_prism_tets(m, tet_idx, a0, c0, d0, a1, c1, d1, fib);
        }
    }

    m->surf_vcache_hash = optimize_surface_with_meshoptimizer(m, nu, nv);
    build_csr_graph(m);
    return m;
}
