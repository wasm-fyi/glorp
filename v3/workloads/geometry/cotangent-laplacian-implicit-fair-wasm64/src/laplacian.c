#include "laplacian.h"
#include "glorp_shim.h"
#include <math.h>
#include <stdlib.h>

typedef struct {
    int32_t row;
    int32_t col;
    double weight;
} Triplet;

static int cmp_triplet(const void *pa, const void *pb) {
    const Triplet *a = (const Triplet *)pa;
    const Triplet *b = (const Triplet *)pb;
    if (a->row != b->row) return (a->row < b->row) ? -1 : 1;
    if (a->col != b->col) return (a->col < b->col) ? -1 : 1;
    return 0;
}

static inline double clamp_cot(double c) {
    if (c < 0.0) return 0.0;
    if (c > 1000.0) return 1000.0;
    return c;
}

CotanCSR *cotan_csr_alloc(const TriMesh *m) {
    int32_t n = m->num_verts;
    int32_t nt = m->num_tris;
    // Upper bound on triplets: 6 off-diagonals per triangle + n diagonals
    int32_t max_trips = nt * 6 + n;
    Triplet *trips = (Triplet *)glorp_malloc((size_t)max_trips * sizeof(Triplet));
    int32_t tc = 0;

    for (int32_t i = 0; i < n; i++) {
        trips[tc++] = (Triplet){i, i, 0.0};
    }
    for (int32_t t = 0; t < nt; t++) {
        int32_t v[3] = {m->tri_v0[t], m->tri_v1[t], m->tri_v2[t]};
        for (int e = 0; e < 3; e++) {
            int32_t a = v[e];
            int32_t b = v[(e + 1) % 3];
            trips[tc++] = (Triplet){a, b, 0.0};
            trips[tc++] = (Triplet){b, a, 0.0};
        }
    }

    qsort(trips, (size_t)tc, sizeof(Triplet), cmp_triplet);

    // Count unique (row, col) pairs
    int32_t nnz = 0;
    for (int32_t i = 0; i < tc; i++) {
        if (i == 0 || trips[i].row != trips[i - 1].row || trips[i].col != trips[i - 1].col) {
            nnz++;
        }
    }

    CotanCSR *csr = (CotanCSR *)glorp_malloc(sizeof(CotanCSR));
    csr->n = n;
    csr->nnz = nnz;
    csr->row_ptr = (int32_t *)glorp_calloc((size_t)(n + 1), sizeof(int32_t));
    csr->col_idx = (int32_t *)glorp_malloc((size_t)nnz * sizeof(int32_t));
    csr->stiff_val = (double *)glorp_calloc((size_t)nnz, sizeof(double));
    csr->mass_diag = (double *)glorp_calloc((size_t)n, sizeof(double));
    csr->sys_val = (double *)glorp_calloc((size_t)nnz, sizeof(double));
    csr->inv_diag = (double *)glorp_calloc((size_t)n, sizeof(double));

    int32_t idx = 0;
    for (int32_t i = 0; i < tc; i++) {
        if (i == 0 || trips[i].row != trips[i - 1].row || trips[i].col != trips[i - 1].col) {
            csr->col_idx[idx++] = trips[i].col;
            csr->row_ptr[trips[i].row + 1]++;
        }
    }
    for (int32_t r = 0; r < n; r++) {
        csr->row_ptr[r + 1] += csr->row_ptr[r];
    }
    return csr;
}

static int32_t csr_find_slot(const CotanCSR *csr, int32_t row, int32_t col) {
    int32_t lo = csr->row_ptr[row];
    int32_t hi = csr->row_ptr[row + 1] - 1;
    while (lo <= hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        int32_t c = csr->col_idx[mid];
        if (c == col) return mid;
        if (c < col) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

void cotan_csr_assemble(CotanCSR *csr, const TriMesh *m, double dt) {
    int32_t n = csr->n;
    for (int32_t i = 0; i < csr->nnz; i++) csr->stiff_val[i] = 0.0;
    for (int32_t i = 0; i < n; i++) csr->mass_diag[i] = 0.0;

    for (int32_t t = 0; t < m->num_tris; t++) {
        int32_t i0 = m->tri_v0[t], i1 = m->tri_v1[t], i2 = m->tri_v2[t];
        double p0x = m->vx[i0], p0y = m->vy[i0], p0z = m->vz[i0];
        double p1x = m->vx[i1], p1y = m->vy[i1], p1z = m->vz[i1];
        double p2x = m->vx[i2], p2y = m->vy[i2], p2z = m->vz[i2];

        // Edge vectors opposite vertices 0, 1, 2
        double e01x = p1x - p0x, e01y = p1y - p0y, e01z = p1z - p0z;
        double e12x = p2x - p1x, e12y = p2y - p1y, e12z = p2z - p1z;
        double e20x = p0x - p2x, e20y = p0y - p2y, e20z = p0z - p2z;

        double l01_2 = e01x * e01x + e01y * e01y + e01z * e01z;
        double l12_2 = e12x * e12x + e12y * e12y + e12z * e12z;
        double l20_2 = e20x * e20x + e20y * e20y + e20z * e20z;

        double cx = e01y * (-e20z) - e01z * (-e20y);
        double cy = e01z * (-e20x) - e01x * (-e20z);
        double cz = e01x * (-e20y) - e01y * (-e20x);
        double dbl_area = sqrt(cx * cx + cy * cy + cz * cz);
        if (dbl_area < 1e-14) dbl_area = 1e-14;

        // Dot products at corners 0, 1, 2
        double d0 = e01x * (-e20x) + e01y * (-e20y) + e01z * (-e20z);
        double d1 = (-e01x) * e12x + (-e01y) * e12y + (-e01z) * e12z;
        double d2 = (-e12x) * e20x + (-e12y) * e20y + (-e12z) * e20z;

        double cot0 = clamp_cot(d0 / dbl_area);
        double cot1 = clamp_cot(d1 / dbl_area);
        double cot2 = clamp_cot(d2 / dbl_area);

        // Stiffness contributions: edge (1,2) gets 0.5*cot0, (2,0) gets 0.5*cot1, (0,1) gets 0.5*cot2
        double w12 = 0.5 * cot0;
        double w20 = 0.5 * cot1;
        double w01 = 0.5 * cot2;

        // Accumulate symmetric stiffness S (positive diagonal, negative off-diagonal)
        int32_t s00 = csr_find_slot(csr, i0, i0);
        int32_t s11 = csr_find_slot(csr, i1, i1);
        int32_t s22 = csr_find_slot(csr, i2, i2);
        csr->stiff_val[s00] += w01 + w20;
        csr->stiff_val[s11] += w01 + w12;
        csr->stiff_val[s22] += w12 + w20;

        csr->stiff_val[csr_find_slot(csr, i0, i1)] -= w01;
        csr->stiff_val[csr_find_slot(csr, i1, i0)] -= w01;
        csr->stiff_val[csr_find_slot(csr, i1, i2)] -= w12;
        csr->stiff_val[csr_find_slot(csr, i2, i1)] -= w12;
        csr->stiff_val[csr_find_slot(csr, i2, i0)] -= w20;
        csr->stiff_val[csr_find_slot(csr, i0, i2)] -= w20;

        // Meyer-Desbrun mixed Voronoi vertex area
        double area = 0.5 * dbl_area;
        if (d0 >= 0.0 && d1 >= 0.0 && d2 >= 0.0) {
            csr->mass_diag[i0] += 0.125 * (l01_2 * cot2 + l20_2 * cot1);
            csr->mass_diag[i1] += 0.125 * (l01_2 * cot2 + l12_2 * cot0);
            csr->mass_diag[i2] += 0.125 * (l12_2 * cot0 + l20_2 * cot1);
        } else if (d0 < 0.0) {
            csr->mass_diag[i0] += 0.5 * area;
            csr->mass_diag[i1] += 0.25 * area;
            csr->mass_diag[i2] += 0.25 * area;
        } else if (d1 < 0.0) {
            csr->mass_diag[i1] += 0.5 * area;
            csr->mass_diag[i0] += 0.25 * area;
            csr->mass_diag[i2] += 0.25 * area;
        } else {
            csr->mass_diag[i2] += 0.5 * area;
            csr->mass_diag[i0] += 0.25 * area;
            csr->mass_diag[i1] += 0.25 * area;
        }
    }

    // Build implicit system A = M + dt * S (Dirichlet identity row for boundary vertices)
    for (int32_t r = 0; r < n; r++) {
        if (csr->mass_diag[r] < 1e-12) csr->mass_diag[r] = 1e-12;
        int32_t bnd = m->is_boundary[r];
        for (int32_t k = csr->row_ptr[r]; k < csr->row_ptr[r + 1]; k++) {
            int32_t c = csr->col_idx[k];
            if (bnd) {
                csr->sys_val[k] = (c == r) ? csr->mass_diag[r] : 0.0;
            } else if (m->is_boundary[c]) {
                // Keep symmetric Dirichlet elimination: boundary stays fixed in RHS
                csr->sys_val[k] = dt * csr->stiff_val[k];
            } else if (c == r) {
                csr->sys_val[k] = csr->mass_diag[r] + dt * csr->stiff_val[k];
            } else {
                csr->sys_val[k] = dt * csr->stiff_val[k];
            }
        }
        int32_t diag_slot = csr_find_slot(csr, r, r);
        double dval = csr->sys_val[diag_slot];
        csr->inv_diag[r] = (dval > 1e-14) ? (1.0 / dval) : 1.0;
    }
}

double cotan_dirichlet_energy(const CotanCSR *csr, const TriMesh *m) {
    double energy = 0.0;
    for (int32_t r = 0; r < csr->n; r++) {
        double sx = 0.0, sy = 0.0, sz = 0.0;
        for (int32_t k = csr->row_ptr[r]; k < csr->row_ptr[r + 1]; k++) {
            int32_t c = csr->col_idx[k];
            double w = csr->stiff_val[k];
            sx += w * m->vx[c];
            sy += w * m->vy[c];
            sz += w * m->vz[c];
        }
        energy += m->vx[r] * sx + m->vy[r] * sy + m->vz[r] * sz;
    }
    return 0.5 * energy;
}
