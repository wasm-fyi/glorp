#include "helmholtz.h"

static void insert_neighbor(int *head, int *cols, int *next, int *count, int r, int c) {
    for (int e = head[r]; e != -1; e = next[e]) {
        if (cols[e] == c) return;
    }
    int idx = (*count)++;
    cols[idx] = c;
    next[idx] = head[r];
    head[r] = idx;
}

ComplexCSR *csr_build_sparsity(const AcousticMesh *mesh) {
    int n = mesh->n_nodes;
    int max_entries = 12 * mesh->n_tris + n + 4 * mesh->n_bedges;
    int *head = (int *)glorp_malloc(sizeof(int) * (size_t)n);
    int *cols = (int *)glorp_malloc(sizeof(int) * (size_t)max_entries);
    int *next = (int *)glorp_malloc(sizeof(int) * (size_t)max_entries);
    for (int i = 0; i < n; i++) head[i] = -1;

    int count = 0;
    for (int i = 0; i < n; i++) {
        insert_neighbor(head, cols, next, &count, i, i);
    }
    for (int t = 0; t < mesh->n_tris; t++) {
        int v[3] = {mesh->tris[t].n0, mesh->tris[t].n1, mesh->tris[t].n2};
        for (int a = 0; a < 3; a++) {
            for (int b = 0; b < 3; b++) {
                insert_neighbor(head, cols, next, &count, v[a], v[b]);
            }
        }
    }

    int *row_ptr = (int *)glorp_malloc(sizeof(int) * (size_t)(n + 1));
    int *col_idx = (int *)glorp_malloc(sizeof(int) * (size_t)count);
    int *diag_idx = (int *)glorp_malloc(sizeof(int) * (size_t)n);

    int pos = 0;
    for (int r = 0; r < n; r++) {
        row_ptr[r] = pos;
        int start = pos;
        for (int e = head[r]; e != -1; e = next[e]) {
            col_idx[pos++] = cols[e];
        }
        /* Insertion sort row columns ascending */
        for (int i = start + 1; i < pos; i++) {
            int key = col_idx[i];
            int j = i - 1;
            while (j >= start && col_idx[j] > key) {
                col_idx[j + 1] = col_idx[j];
                j--;
            }
            col_idx[j + 1] = key;
        }
        for (int i = start; i < pos; i++) {
            if (col_idx[i] == r) { diag_idx[r] = i; break; }
        }
    }
    row_ptr[n] = pos;

    glorp_free(next);
    glorp_free(cols);
    glorp_free(head);

    ComplexCSR *csr = (ComplexCSR *)glorp_malloc(sizeof(ComplexCSR));
    csr->n = n;
    csr->nnz = pos;
    csr->row_ptr = row_ptr;
    csr->col_idx = col_idx;
    csr->diag_idx = diag_idx;
    csr->K_val = (double *)glorp_malloc(sizeof(double) * (size_t)pos);
    csr->M_val = (double *)glorp_malloc(sizeof(double) * (size_t)pos);
    csr->C_val = (c64 *)glorp_malloc(sizeof(c64) * (size_t)pos);
    csr->A_val = (c64 *)glorp_malloc(sizeof(c64) * (size_t)pos);
    csr->ilu_val = (c64 *)glorp_malloc(sizeof(c64) * (size_t)pos);
    return csr;
}

static int csr_find_slot(const ComplexCSR *csr, int r, int c) {
    int lo = csr->row_ptr[r];
    int hi = csr->row_ptr[r + 1] - 1;
    while (lo <= hi) {
        int mid = (lo + hi) >> 1;
        int mc = csr->col_idx[mid];
        if (mc == c) return mid;
        if (mc < c) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

void fem_assemble_base_matrices(const AcousticMesh *mesh, ComplexCSR *csr) {
    for (int i = 0; i < csr->nnz; i++) {
        csr->K_val[i] = 0.0;
        csr->M_val[i] = 0.0;
        csr->C_val[i] = c_make(0.0, 0.0);
    }

    for (int t = 0; t < mesh->n_tris; t++) {
        int v[3] = {mesh->tris[t].n0, mesh->tris[t].n1, mesh->tris[t].n2};
        double x0 = mesh->x[v[0]], y0 = mesh->y[v[0]];
        double x1 = mesh->x[v[1]], y1 = mesh->y[v[1]];
        double x2 = mesh->x[v[2]], y2 = mesh->y[v[2]];

        double det = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
        double area = 0.5 * fabs(det);
        if (area < 1e-18) continue;

        double b[3] = {y1 - y2, y2 - y0, y0 - y1};
        double c[3] = {x2 - x1, x0 - x2, x1 - x0};
        double inv4A = 1.0 / (4.0 * area);

        for (int i = 0; i < 3; i++) {
            for (int j = 0; j < 3; j++) {
                double ke = (b[i] * b[j] + c[i] * c[j]) * inv4A;
                double me = (i == j) ? (area / 6.0) : (area / 12.0);
                int slot = csr_find_slot(csr, v[i], v[j]);
                if (slot >= 0) {
                    csr->K_val[slot] += ke;
                    csr->M_val[slot] += me;
                }
            }
        }
    }
}

void fem_assemble_frequency(
    const AcousticMesh *mesh,
    ComplexCSR *csr,
    double k_wave,
    double damping_shift,
    c64 *rhs
) {
    int n = csr->n;
    for (int i = 0; i < n; i++) rhs[i] = c_make(0.0, 0.0);
    for (int i = 0; i < csr->nnz; i++) csr->C_val[i] = c_make(0.0, 0.0);

    /* Robin impedance & incident source assembly via Wasm 3.0 typed-function-reference dispatch */
    for (int e = 0; e < mesh->n_bedges; e++) {
        BEdge be = mesh->bedges[e];
        double ym = 0.5 * (mesh->y[be.n0] + mesh->y[be.n1]);
        double admittance = helmholtz_eval_bc_ref(be.bc_kind, k_wave, ym);

        c64 c_coeff;
        if (be.bc_kind == BC_POROUS) {
            /* Complex perforated liner admittance: Y = R + i X */
            c_coeff = c_make(0.35 * admittance * k_wave, 0.65 * admittance * k_wave);
        } else {
            /* Sommerfeld non-reflecting boundary: \partial_n p + i k p = ... */
            c_coeff = c_make(0.0, k_wave * admittance);
        }

        double len = be.length;
        int idx[2] = {be.n0, be.n1};
        for (int a = 0; a < 2; a++) {
            for (int b = 0; b < 2; b++) {
                double w = (a == b) ? (len / 3.0) : (len / 6.0);
                int slot = csr_find_slot(csr, idx[a], idx[b]);
                if (slot >= 0) {
                    csr->C_val[slot].re += c_coeff.re * w;
                    csr->C_val[slot].im += c_coeff.im * w;
                }
            }
            if (be.bc_kind == BC_INLET) {
                /* Incident unit plane wave p_inc = 1 -> RHS = 2 * i * k * \int \phi_a ds */
                double modal = 1.0 + 0.15 * cos(6.0 * ym);
                rhs[idx[a]].im += 2.0 * k_wave * modal * (0.5 * len);
            }
        }
    }

    /* A = K - (k^2 - i * damping_shift) M + C */
    double k2 = k_wave * k_wave;
    for (int i = 0; i < csr->nnz; i++) {
        double a_re = csr->K_val[i] - k2 * csr->M_val[i] + csr->C_val[i].re;
        double a_im = damping_shift * csr->M_val[i] + csr->C_val[i].im;
        csr->A_val[i] = c_make(a_re, a_im);
    }
}
