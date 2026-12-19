module tet_mesh;

@nogc nothrow:

enum int MAX_NODES3D = 600;
enum int MAX_TETS    = 2400;

struct TetMesh {
    int num_nodes;
    int num_tets;
    double[3][MAX_NODES3D] coords = 0.0;
    ubyte[MAX_NODES3D] is_clamped;
    ubyte[MAX_NODES3D] is_loaded;
    int[4][MAX_TETS] tets;
    double length_x = 0.0;
}

void buildCantileverTetMesh(TetMesh* m, int nx, int ny, int nz, int mode) {
    m.num_nodes = 0;
    m.num_tets = 0;
    m.length_x = 2.4;

    double hx = m.length_x / cast(double)(nx - 1);
    double hy = 0.6 / cast(double)(ny - 1);
    double hz = 0.6 / cast(double)(nz - 1);

    int[8][8][16] nid;

    for (int ix = 0; ix < nx; ix++) {
        for (int iy = 0; iy < ny; iy++) {
            for (int iz = 0; iz < nz; iz++) {
                double x = ix * hx;
                double y = -0.3 + iy * hy;
                double z = -0.3 + iz * hz;

                bool clamped = (ix == 0);
                bool loaded  = (ix == nx - 1);

                // Perturb interior nodes deterministically so tetrahedra are non-uniform
                if (!clamped && !loaded && iy > 0 && iy < ny - 1 && iz > 0 && iz < nz - 1) {
                    ulong seed = (cast(ulong)(ix * 73856093 ^ iy * 19349663 ^ iz * 83492791 ^ (mode * 997))) * 0x9E3779B97F4A7C15UL;
                    seed ^= seed >> 29;
                    x += (cast(double)(cast(long)(seed & 0xFF) - 128) / 128.0) * 0.12 * hx;
                    y += (cast(double)(cast(long)((seed >> 8) & 0xFF) - 128) / 128.0) * 0.12 * hy;
                    z += (cast(double)(cast(long)((seed >> 16) & 0xFF) - 128) / 128.0) * 0.12 * hz;
                }

                int id = m.num_nodes++;
                nid[ix][iy][iz] = id;
                m.coords[id][0] = x;
                m.coords[id][1] = y;
                m.coords[id][2] = z;
                m.is_clamped[id] = clamped ? 1 : 0;
                m.is_loaded[id]  = loaded  ? 1 : 0;
            }
        }
    }

    // Subdivide each hexahedral voxel into 6 Freudenthal/Kuhn tetrahedra
    for (int ix = 0; ix < nx - 1; ix++) {
        for (int iy = 0; iy < ny - 1; iy++) {
            for (int iz = 0; iz < nz - 1; iz++) {
                int v0 = nid[ix    ][iy    ][iz    ];
                int v1 = nid[ix + 1][iy    ][iz    ];
                int v2 = nid[ix + 1][iy + 1][iz    ];
                int v3 = nid[ix    ][iy + 1][iz    ];
                int v4 = nid[ix    ][iy    ][iz + 1];
                int v5 = nid[ix + 1][iy    ][iz + 1];
                int v6 = nid[ix + 1][iy + 1][iz + 1];
                int v7 = nid[ix    ][iy + 1][iz + 1];

                int[4][6] sub = [
                    [ v0, v1, v2, v6 ],
                    [ v0, v2, v3, v6 ],
                    [ v0, v3, v7, v6 ],
                    [ v0, v7, v4, v6 ],
                    [ v0, v4, v5, v6 ],
                    [ v0, v5, v1, v6 ]
                ];
                for (int t = 0; t < 6; t++) {
                    int tid = m.num_tets++;
                    m.tets[tid][0] = sub[t][0];
                    m.tets[tid][1] = sub[t][1];
                    m.tets[tid][2] = sub[t][2];
                    m.tets[tid][3] = sub[t][3];
                }
            }
        }
    }
}
