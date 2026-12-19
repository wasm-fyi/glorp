module mesh_2d;

import math_pure;

@nogc nothrow:

extern(C) {
    void fem_slab_reset();
    void fem_slab_store_node(int idx, double x, double y, double bc_val, int is_bc);
    int  fem_slab_load_node(int idx, double* out_xyb);
    void fem_slab_store_tri(int idx, int v0, int v1, int v2, int mat);
    void fem_slab_load_tri(int idx, int* out_v3m);
}

enum int MAX_NODES = 1600;
enum int MAX_TRIS  = 3200;

struct Mesh2D {
    int num_nodes;
    int num_tris;
    int grid_n;
}

private double boundaryExact(double x, double y, int mode) {
    if (mode == 0) {
        // L-shaped domain smooth harmonic + oscillatory BC
        return 0.5 * (x * x - y * y) + 0.2 * sinD(PI * x) * cosD(PI * y);
    } else {
        // Unit square manufactured solution u = sin(pi*x)*sin(pi*y) + 0.25*x*(1-x)*y
        return sinD(PI * x) * sinD(PI * y) + 0.25 * x * (1.0 - x) * y;
    }
}

void buildMesh2D(Mesh2D* m, int n_side, int mode) {
    fem_slab_reset();
    m.grid_n = n_side;
    m.num_nodes = 0;
    m.num_tris = 0;

    int[36][36] vid;
    for (int j = 0; j < 36; j++)
        for (int i = 0; i < 36; i++)
            vid[j][i] = -1;

    int mid = n_side / 2;
    double h = (mode == 0) ? (2.0 / cast(double)n_side) : (1.0 / cast(double)n_side);

    for (int j = 0; j <= n_side; j++) {
        for (int i = 0; i <= n_side; i++) {
            // For L-shaped domain (mode==0), cut out quadrant (i > mid && j < mid)
            if (mode == 0 && i > mid && j < mid) continue;

            double x = (mode == 0) ? (-1.0 + i * h) : (i * h);
            double y = (mode == 0) ? (-1.0 + j * h) : (j * h);

            bool on_bc = (i == 0 || j == 0 || i == n_side || j == n_side);
            if (mode == 0 && ((i == mid && j <= mid) || (j == mid && i >= mid))) {
                on_bc = true;
            }

            // Deterministic interior perturbation for unstructured triangle shapes
            if (!on_bc) {
                ulong seed = (cast(ulong)(j * 131 + i * 977 + mode * 17)) * 0x9E3779B97F4A7C15UL;
                seed ^= seed >> 30;
                double jx = (cast(double)(cast(long)(seed & 0xFFFF) - 32768) / 32768.0) * 0.16 * h;
                double jy = (cast(double)(cast(long)((seed >> 16) & 0xFFFF) - 32768) / 32768.0) * 0.16 * h;
                x += jx;
                y += jy;
            }

            int id = m.num_nodes++;
            vid[j][i] = id;
            double bc_val = on_bc ? boundaryExact(x, y, mode) : 0.0;
            fem_slab_store_node(id, x, y, bc_val, on_bc ? 1 : 0);
        }
    }

    for (int j = 0; j < n_side; j++) {
        for (int i = 0; i < n_side; i++) {
            int n00 = vid[j][i];
            int n10 = vid[j][i + 1];
            int n01 = vid[j + 1][i];
            int n11 = vid[j + 1][i + 1];
            if (n00 < 0 || n10 < 0 || n01 < 0 || n11 < 0) continue;

            int mat = ((i + j) & 1);
            if (((i ^ j) & 1) == 0) {
                fem_slab_store_tri(m.num_tris++, n00, n10, n11, mat);
                fem_slab_store_tri(m.num_tris++, n00, n11, n01, mat);
            } else {
                fem_slab_store_tri(m.num_tris++, n00, n10, n01, mat);
                fem_slab_store_tri(m.num_tris++, n10, n11, n01, mat);
            }
        }
    }
}
