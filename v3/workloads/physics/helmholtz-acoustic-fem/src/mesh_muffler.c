#include "helmholtz.h"

AcousticMesh *build_muffler_mesh(int nx_in, int nx_ch, int nx_out, int ny_duct, int ny_ch) {
    /*
     * 2D reactive expansion-chamber muffler with inlet duct, wider expansion chamber,
     * and outlet duct. Total grid spans nx = nx_in + nx_ch + nx_out columns.
     */
    int nx = nx_in + nx_ch + nx_out;
    int ny_total = ny_ch;
    int *node_id = (int *)glorp_malloc(sizeof(int) * (size_t)(nx + 1) * (size_t)(ny_total + 1));
    int max_nodes = (nx + 1) * (ny_total + 1);
    double *xs = (double *)glorp_malloc(sizeof(double) * (size_t)max_nodes);
    double *ys = (double *)glorp_malloc(sizeof(double) * (size_t)max_nodes);

    int pad_y = (ny_ch - ny_duct) / 2;
    double L_in = 0.28;
    double L_ch = 0.36;
    double L_out = 0.28;
    double H_ch = 0.26;
    double dy = H_ch / (double)ny_ch;

    int n_nodes = 0;
    for (int ix = 0; ix <= nx; ix++) {
        double px;
        if (ix <= nx_in) {
            px = L_in * ((double)ix / (double)nx_in);
        } else if (ix <= nx_in + nx_ch) {
            px = L_in + L_ch * ((double)(ix - nx_in) / (double)nx_ch);
        } else {
            px = L_in + L_ch + L_out * ((double)(ix - nx_in - nx_ch) / (double)nx_out);
        }

        int in_chamber = (ix >= nx_in && ix <= nx_in + nx_ch);
        int y_lo = in_chamber ? 0 : pad_y;
        int y_hi = in_chamber ? ny_total : (pad_y + ny_duct);

        for (int iy = 0; iy <= ny_total; iy++) {
            int cell = ix * (ny_total + 1) + iy;
            if (iy >= y_lo && iy <= y_hi) {
                node_id[cell] = n_nodes;
                xs[n_nodes] = px;
                ys[n_nodes] = (double)iy * dy - 0.5 * H_ch;
                n_nodes++;
            } else {
                node_id[cell] = -1;
            }
        }
    }
    (void)0;

    int max_tris = 2 * nx * ny_total;
    Tri *tris = (Tri *)glorp_malloc(sizeof(Tri) * (size_t)max_tris);
    int n_tris = 0;
    for (int ix = 0; ix < nx; ix++) {
        int in_ch_cell = (ix >= nx_in && ix < nx_in + nx_ch);
        int y_lo = in_ch_cell ? 0 : pad_y;
        int y_hi = in_ch_cell ? ny_total : (pad_y + ny_duct);
        for (int iy = y_lo; iy < y_hi; iy++) {
            int v00 = node_id[ix * (ny_total + 1) + iy];
            int v10 = node_id[(ix + 1) * (ny_total + 1) + iy];
            int v01 = node_id[ix * (ny_total + 1) + (iy + 1)];
            int v11 = node_id[(ix + 1) * (ny_total + 1) + (iy + 1)];
            if (v00 >= 0 && v10 >= 0 && v01 >= 0 && v11 >= 0) {
                if ((ix + iy) & 1) {
                    tris[n_tris++] = (Tri){v00, v10, v11};
                    tris[n_tris++] = (Tri){v00, v11, v01};
                } else {
                    tris[n_tris++] = (Tri){v00, v10, v01};
                    tris[n_tris++] = (Tri){v10, v11, v01};
                }
            }
        }
    }

    int max_bedges = 2 * (ny_total + nx) + 32;
    BEdge *bedges = (BEdge *)glorp_malloc(sizeof(BEdge) * (size_t)max_bedges);
    int n_bedges = 0;

    /* Inlet boundary edges at ix = 0 */
    for (int iy = pad_y; iy < pad_y + ny_duct; iy++) {
        int a = node_id[0 * (ny_total + 1) + iy];
        int b = node_id[0 * (ny_total + 1) + (iy + 1)];
        bedges[n_bedges++] = (BEdge){a, b, BC_INLET, fabs(ys[b] - ys[a])};
    }
    /* Outlet boundary edges at ix = nx */
    for (int iy = pad_y; iy < pad_y + ny_duct; iy++) {
        int a = node_id[nx * (ny_total + 1) + iy];
        int b = node_id[nx * (ny_total + 1) + (iy + 1)];
        bedges[n_bedges++] = (BEdge){a, b, BC_OUTLET, fabs(ys[b] - ys[a])};
    }
    /* Porous acoustic liner along top & bottom of expansion chamber */
    for (int ix = nx_in; ix < nx_in + nx_ch; ix++) {
        int ab = node_id[ix * (ny_total + 1) + 0];
        int bb = node_id[(ix + 1) * (ny_total + 1) + 0];
        bedges[n_bedges++] = (BEdge){ab, bb, BC_POROUS, fabs(xs[bb] - xs[ab])};
        int at = node_id[ix * (ny_total + 1) + ny_total];
        int bt = node_id[(ix + 1) * (ny_total + 1) + ny_total];
        bedges[n_bedges++] = (BEdge){at, bt, BC_POROUS, fabs(xs[bt] - xs[at])};
    }

    glorp_free(node_id);

    AcousticMesh *mesh = (AcousticMesh *)glorp_malloc(sizeof(AcousticMesh));
    mesh->n_nodes = n_nodes;
    mesh->n_tris = n_tris;
    mesh->n_bedges = n_bedges;
    mesh->x = xs;
    mesh->y = ys;
    mesh->tris = tris;
    mesh->bedges = bedges;
    return mesh;
}

AcousticMesh *build_cavity_mesh(int nx, int ny) {
    int n_nodes = (nx + 1) * (ny + 1);
    double *xs = (double *)glorp_malloc(sizeof(double) * (size_t)n_nodes);
    double *ys = (double *)glorp_malloc(sizeof(double) * (size_t)n_nodes);
    double Lx = 0.60;
    double Ly = 0.42;

    for (int ix = 0; ix <= nx; ix++) {
        for (int iy = 0; iy <= ny; iy++) {
            int id = ix * (ny + 1) + iy;
            xs[id] = Lx * ((double)ix / (double)nx);
            ys[id] = Ly * ((double)iy / (double)ny);
        }
    }

    int n_tris = 2 * nx * ny;
    Tri *tris = (Tri *)glorp_malloc(sizeof(Tri) * (size_t)n_tris);
    int ti = 0;
    for (int ix = 0; ix < nx; ix++) {
        for (int iy = 0; iy < ny; iy++) {
            int v00 = ix * (ny + 1) + iy;
            int v10 = (ix + 1) * (ny + 1) + iy;
            int v01 = ix * (ny + 1) + (iy + 1);
            int v11 = (ix + 1) * (ny + 1) + (iy + 1);
            tris[ti++] = (Tri){v00, v10, v11};
            tris[ti++] = (Tri){v00, v11, v01};
        }
    }

    int n_bedges = 2 * ny;
    BEdge *bedges = (BEdge *)glorp_malloc(sizeof(BEdge) * (size_t)n_bedges);
    int bi = 0;
    for (int iy = 0; iy < ny; iy++) {
        int a0 = 0 * (ny + 1) + iy;
        int b0 = 0 * (ny + 1) + (iy + 1);
        bedges[bi++] = (BEdge){a0, b0, BC_INLET, Ly / (double)ny};
        int a1 = nx * (ny + 1) + iy;
        int b1 = nx * (ny + 1) + (iy + 1);
        bedges[bi++] = (BEdge){a1, b1, BC_OUTLET, Ly / (double)ny};
    }

    AcousticMesh *mesh = (AcousticMesh *)glorp_malloc(sizeof(AcousticMesh));
    mesh->n_nodes = n_nodes;
    mesh->n_tris = n_tris;
    mesh->n_bedges = n_bedges;
    mesh->x = xs;
    mesh->y = ys;
    mesh->tris = tris;
    mesh->bedges = bedges;
    return mesh;
}
