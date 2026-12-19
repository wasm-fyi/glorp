#include "lp.h"
#include <string.h>

/* ============================================================================
 * Deterministic Netlib-Style Sparse LP Benchmark Suite
 * Constructs 6 classic LP structures in exact standard bounded equality form:
 *   0: afiro_refinery   (sparse multi-product refinery + blending, boxed vars)
 *   1: scagr_staircase  (multi-period staircase production-inventory LP)
 *   2: brandy_blend     (wide-scale blending & process LP exercising Ruiz scaling)
 *   3: ship04_multicomm (capacitated multi-commodity flow, degenerate pivots)
 *   4: stocfor_lshaped  (two-stage stochastic resource planning, block-angular)
 *   5: israel_portfolio (denser multi-sector investment & scheduling LP)
 * ============================================================================ */

static const char *INSTANCE_NAMES[NUM_NETLIB_INSTANCES] = {
    "afiro_refinery",
    "scagr_staircase",
    "brandy_blend",
    "ship04_multicomm",
    "stocfor_lshaped",
    "israel_portfolio"
};

const char *netlib_instance_name(int idx) {
    return (idx >= 0 && idx < NUM_NETLIB_INSTANCES) ? INSTANCE_NAMES[idx] : "unknown";
}

/* Triplet builder for easy sparse LP assembly */
typedef struct {
    int m;
    int n_struct;
    int nnz;
    int cap;
    int *rows;
    int *cols;
    double *vals;
    double *c;
    double *b;
    double *lb;
    double *ub;
    uint8_t *row_sense; /* 0: <=, 1: >=, 2: = */
} LpBuilder;

static void bld_init(LpBuilder *b, int m, int n_struct) {
    memset(b, 0, sizeof(LpBuilder));
    b->m = m;
    b->n_struct = n_struct;
    b->cap = m * 12 + n_struct * 6 + 64;
    b->rows = (int *)glorp_malloc((size_t)b->cap * sizeof(int));
    b->cols = (int *)glorp_malloc((size_t)b->cap * sizeof(int));
    b->vals = (double *)glorp_malloc((size_t)b->cap * sizeof(double));
    b->c = (double *)glorp_calloc((size_t)n_struct, sizeof(double));
    b->b = (double *)glorp_calloc((size_t)m, sizeof(double));
    b->lb = (double *)glorp_calloc((size_t)n_struct, sizeof(double));
    b->ub = (double *)glorp_malloc((size_t)n_struct * sizeof(double));
    b->row_sense = (uint8_t *)glorp_calloc((size_t)m, sizeof(uint8_t));
    for (int j = 0; j < n_struct; j++) b->ub[j] = LP_INF;
}

static void bld_add(LpBuilder *b, int r, int c, double v) {
    if (fabs(v) <= 1e-14) return;
    if (b->nnz >= b->cap) {
        int ncap = b->cap * 2;
        int *nr = (int *)glorp_malloc((size_t)ncap * sizeof(int));
        int *nc = (int *)glorp_malloc((size_t)ncap * sizeof(int));
        double *nv = (double *)glorp_malloc((size_t)ncap * sizeof(double));
        memcpy(nr, b->rows, (size_t)b->nnz * sizeof(int));
        memcpy(nc, b->cols, (size_t)b->nnz * sizeof(int));
        memcpy(nv, b->vals, (size_t)b->nnz * sizeof(double));
        b->rows = nr;
        b->cols = nc;
        b->vals = nv;
        b->cap = ncap;
    }
    b->rows[b->nnz] = r;
    b->cols[b->nnz] = c;
    b->vals[b->nnz] = v;
    b->nnz++;
}

static void bld_finalize(const LpBuilder *b, LpModel *lp) {
    const int m = b->m;
    const int ns = b->n_struct;
    const int nt = ns + m;
    const int total_nnz = b->nnz + m;

    lp->m = m;
    lp->n_struct = ns;
    lp->n_total = nt;
    lp->nnz = total_nnz;
    lp->obj_offset = 0.0;

    lp->col_ptr = (int *)glorp_calloc((size_t)(nt + 1), sizeof(int));
    lp->row_idx = (int *)glorp_malloc((size_t)total_nnz * sizeof(int));
    lp->val = (double *)glorp_malloc((size_t)total_nnz * sizeof(double));
    lp->c = (double *)glorp_calloc((size_t)nt, sizeof(double));
    lp->b = (double *)glorp_malloc((size_t)m * sizeof(double));
    lp->lb = (double *)glorp_calloc((size_t)nt, sizeof(double));
    lp->ub = (double *)glorp_malloc((size_t)nt * sizeof(double));
    lp->row_scale = (double *)glorp_malloc((size_t)m * sizeof(double));
    lp->col_scale = (double *)glorp_malloc((size_t)nt * sizeof(double));

    for (int i = 0; i < m; i++) {
        lp->b[i] = b->b[i];
        lp->row_scale[i] = 1.0;
    }
    for (int j = 0; j < ns; j++) {
        lp->c[j] = b->c[j];
        lp->lb[j] = b->lb[j];
        lp->ub[j] = b->ub[j];
        lp->col_scale[j] = 1.0;
    }
    /* Logical columns n_struct + i with +1.0 in row i:
     *   <= : A x + s = b,  0 <= s <= INF
     *   >= : A x + s = b, -INF <= s <= 0
     *   =  : A x + s = b,  0 <= s <= 0  (fixed logical -> triggers Phase I!)
     */
    for (int i = 0; i < m; i++) {
        int col = ns + i;
        lp->c[col] = 0.0;
        lp->col_scale[col] = 1.0;
        if (b->row_sense[i] == 0) {
            lp->lb[col] = 0.0;
            lp->ub[col] = LP_INF;
        } else if (b->row_sense[i] == 1) {
            lp->lb[col] = -LP_INF;
            lp->ub[col] = 0.0;
        } else {
            lp->lb[col] = 0.0;
            lp->ub[col] = 0.0;
        }
    }

    /* Deduplicate and sum any repeated (row, col) triplets into canonical CSC */
    int *row_mark = (int *)glorp_calloc((size_t)m, sizeof(int));
    int *row_pos = (int *)glorp_calloc((size_t)m, sizeof(int));
    int stamp = 1;

    /* Bucket triplets by column first */
    int *raw_cnt = (int *)glorp_calloc((size_t)ns, sizeof(int));
    for (int k = 0; k < b->nnz; k++) raw_cnt[b->cols[k]]++;
    int *raw_ptr = (int *)glorp_calloc((size_t)(ns + 1), sizeof(int));
    for (int j = 0; j < ns; j++) {
        raw_ptr[j + 1] = raw_ptr[j] + raw_cnt[j];
        raw_cnt[j] = raw_ptr[j];
    }
    int *tmp_r = (int *)glorp_malloc((size_t)(b->nnz + 1) * sizeof(int));
    double *tmp_v = (double *)glorp_malloc((size_t)(b->nnz + 1) * sizeof(double));
    for (int k = 0; k < b->nnz; k++) {
        int col = b->cols[k];
        int p = raw_cnt[col]++;
        tmp_r[p] = b->rows[k];
        tmp_v[p] = b->vals[k];
    }

    int out_nnz = 0;
    lp->col_ptr[0] = 0;
    for (int j = 0; j < ns; j++) {
        stamp++;
        for (int p = raw_ptr[j]; p < raw_ptr[j + 1]; p++) {
            int r = tmp_r[p];
            double v = tmp_v[p];
            if (row_mark[r] != stamp) {
                row_mark[r] = stamp;
                row_pos[r] = out_nnz;
                lp->row_idx[out_nnz] = r;
                lp->val[out_nnz] = v;
                out_nnz++;
            } else {
                lp->val[row_pos[r]] += v;
            }
        }
        /* Compact out any cancelled zeros in this column */
        int write_p = lp->col_ptr[j];
        for (int p = lp->col_ptr[j]; p < out_nnz; p++) {
            if (fabs(lp->val[p]) > 1e-13) {
                lp->row_idx[write_p] = lp->row_idx[p];
                lp->val[write_p] = lp->val[p];
                write_p++;
            }
        }
        out_nnz = write_p;
        lp->col_ptr[j + 1] = out_nnz;
    }
    for (int i = 0; i < m; i++) {
        lp->row_idx[out_nnz] = i;
        lp->val[out_nnz] = 1.0;
        out_nnz++;
        lp->col_ptr[ns + i + 1] = out_nnz;
    }
    lp->nnz = out_nnz;
}

static void lp_clone(const LpModel *src, LpModel *dst) {
    *dst = *src;
    const int m = src->m;
    const int nt = src->n_total;
    const int nnz = src->nnz;
    dst->col_ptr = (int *)glorp_malloc((size_t)(nt + 1) * sizeof(int));
    dst->row_idx = (int *)glorp_malloc((size_t)nnz * sizeof(int));
    dst->val = (double *)glorp_malloc((size_t)nnz * sizeof(double));
    dst->c = (double *)glorp_malloc((size_t)nt * sizeof(double));
    dst->b = (double *)glorp_malloc((size_t)m * sizeof(double));
    dst->lb = (double *)glorp_malloc((size_t)nt * sizeof(double));
    dst->ub = (double *)glorp_malloc((size_t)nt * sizeof(double));
    dst->row_scale = (double *)glorp_malloc((size_t)m * sizeof(double));
    dst->col_scale = (double *)glorp_malloc((size_t)nt * sizeof(double));

    memcpy(dst->col_ptr, src->col_ptr, (size_t)(nt + 1) * sizeof(int));
    memcpy(dst->row_idx, src->row_idx, (size_t)nnz * sizeof(int));
    memcpy(dst->val, src->val, (size_t)nnz * sizeof(double));
    memcpy(dst->c, src->c, (size_t)nt * sizeof(double));
    memcpy(dst->b, src->b, (size_t)m * sizeof(double));
    memcpy(dst->lb, src->lb, (size_t)nt * sizeof(double));
    memcpy(dst->ub, src->ub, (size_t)nt * sizeof(double));
    memcpy(dst->row_scale, src->row_scale, (size_t)m * sizeof(double));
    memcpy(dst->col_scale, src->col_scale, (size_t)nt * sizeof(double));
}

static double rand_uniform(uint64_t *rng, double lo, double hi) {
    uint64_t r = glorp_splitmix64(rng);
    double u = (double)(r >> 11) * (1.0 / 9007199254740992.0);
    return lo + u * (hi - lo);
}

/* Instance 0: AFIRO/ADLITTLE-style sparse refinery & blending LP (64 rows, 112 cols) */
static void gen_afiro_refinery(LpBuilder *b) {
    uint64_t rng = 0xA1F0123456789ABCULL;
    const int m = 64, n = 112;
    bld_init(b, m, n);

    /* Create guaranteed feasible interior reference point x_ref in [lb, ub] */
    double x_ref[112];
    for (int j = 0; j < n; j++) {
        b->lb[j] = (j % 5 == 0) ? 0.5 : 0.0;
        b->ub[j] = (j % 3 == 0) ? (8.0 + rand_uniform(&rng, 2.0, 14.0)) : 25.0;
        x_ref[j] = b->lb[j] + 0.35 * (b->ub[j] - b->lb[j]);
        b->c[j] = rand_uniform(&rng, -18.0, 12.0);
    }

    /* Sparse process balance equations (rows 0..27 equality, 28..47 <=, 48..63 >=) */
    for (int i = 0; i < m; i++) {
        double rhs = 0.0;
        int deg = (i < 28) ? 6 : 8;
        for (int k = 0; k < deg; k++) {
            int j = (i * 3 + k * 7 + (int)(glorp_splitmix64(&rng) % 5)) % n;
            double v = rand_uniform(&rng, 0.4, 3.5);
            if (i < 28 && (k & 1)) v = -v;
            bld_add(b, i, j, v);
            rhs += v * x_ref[j];
        }
        /* Ensure unique column touches so basis is well-conditioned */
        int anchor = i % n;
        double av = (i < 28) ? 1.75 : 1.25;
        bld_add(b, i, anchor, av);
        rhs += av * x_ref[anchor];

        if (i < 28) {
            b->row_sense[i] = 2; /* equality */
            b->b[i] = rhs;
        } else if (i < 48) {
            b->row_sense[i] = 0; /* <= */
            b->b[i] = rhs + rand_uniform(&rng, 1.5, 6.0);
        } else {
            b->row_sense[i] = 1; /* >= */
            b->b[i] = rhs - rand_uniform(&rng, 1.0, 4.0);
        }
    }
}

/* Instance 1: SCAGR/SC205-style multi-period staircase LP (12 periods: 96 rows, 168 cols) */
static void gen_scagr_staircase(LpBuilder *b) {
    uint64_t rng = 0x5CA9002057778899ULL;
    const int T = 12;
    const int rows_per_t = 8;
    const int vars_per_t = 14;
    const int m = T * rows_per_t;   /* 96 */
    const int n = T * vars_per_t;   /* 168 */
    bld_init(b, m, n);

    double x_ref[168];
    for (int t = 0; t < T; t++) {
        double disc = 1.0 / (1.0 + 0.04 * (double)t);
        for (int v = 0; v < vars_per_t; v++) {
            int j = t * vars_per_t + v;
            b->lb[j] = 0.0;
            b->ub[j] = (v < 6) ? 18.0 : 40.0;
            x_ref[j] = (v < 6) ? 5.0 : 8.0;
            /* Production cost positive, sales revenue negative */
            b->c[j] = disc * ((v < 8) ? rand_uniform(&rng, 2.0, 9.0) : -rand_uniform(&rng, 3.0, 11.0));
        }
    }

    /* Block-bidiagonal staircase coupling between period t-1 and period t */
    for (int t = 0; t < T; t++) {
        for (int r = 0; r < rows_per_t; r++) {
            int i = t * rows_per_t + r;
            double rhs = 0.0;
            /* Local period t activity */
            for (int k = 0; k < 5; k++) {
                int j = t * vars_per_t + ((r * 2 + k * 3) % vars_per_t);
                double coeff = (r < 4) ? ((k == 0) ? 1.0 : ((k & 1) ? -0.85 : 1.15))
                                       : rand_uniform(&rng, 0.5, 2.5);
                bld_add(b, i, j, coeff);
                rhs += coeff * x_ref[j];
            }
            /* Carryover inventory/capacity from period t-1 */
            if (t > 0 && r < 5) {
                int j_prev = (t - 1) * vars_per_t + (r + 4);
                double carry = -0.92;
                bld_add(b, i, j_prev, carry);
                rhs += carry * x_ref[j_prev];
            }
            if (r < 4) {
                b->row_sense[i] = 2; /* inventory balance equality */
                b->b[i] = rhs;
            } else if (r < 7) {
                b->row_sense[i] = 0; /* capacity <= */
                b->b[i] = rhs + rand_uniform(&rng, 2.0, 8.0);
            } else {
                b->row_sense[i] = 1; /* minimum demand >= */
                b->b[i] = rhs - rand_uniform(&rng, 1.5, 5.0);
            }
        }
    }
}

/* Instance 2: BRANDY/SHARE1B-style wide-scale blending LP (72 rows, 136 cols) */
static void gen_brandy_blend(LpBuilder *b) {
    uint64_t rng = 0xB8A0D100FACE1234ULL;
    const int m = 72, n = 136;
    bld_init(b, m, n);

    double x_ref[136];
    double col_mag[136];
    for (int j = 0; j < n; j++) {
        /* Deliberately vary column scales by 10^-2 .. 10^+2 to stress Ruiz scaling! */
        double scale = (j % 4 == 0) ? 0.02 : ((j % 4 == 1) ? 1.0 : ((j % 4 == 2) ? 15.0 : 80.0));
        col_mag[j] = scale;
        b->lb[j] = 0.0;
        b->ub[j] = 12.0 / scale;
        x_ref[j] = 4.0 / scale;
        b->c[j] = rand_uniform(&rng, -14.0, 16.0) * scale;
    }

    for (int i = 0; i < m; i++) {
        double r_scale = (i % 3 == 0) ? 0.05 : ((i % 3 == 1) ? 1.0 : 40.0);
        double rhs = 0.0;
        for (int k = 0; k < 7; k++) {
            int j = (i * 5 + k * 13) % n;
            double v = rand_uniform(&rng, 0.3, 2.8) * r_scale * col_mag[j];
            if (i < 24 && (k % 3 == 0)) v = -v;
            bld_add(b, i, j, v);
            rhs += v * x_ref[j];
        }
        int anchor = i % n;
        double av = 1.5 * r_scale * col_mag[anchor];
        bld_add(b, i, anchor, av);
        rhs += av * x_ref[anchor];

        if (i < 24) {
            b->row_sense[i] = 2;
            b->b[i] = rhs;
        } else if (i < 54) {
            b->row_sense[i] = 0;
            b->b[i] = rhs + 2.5 * r_scale;
        } else {
            b->row_sense[i] = 1;
            b->b[i] = rhs - 1.5 * r_scale;
        }
    }
}

/* Instance 3: SHIP04-style capacitated multi-commodity network flow LP (84 rows, 180 cols) */
static void gen_ship04_multicomm(LpBuilder *b) {
    uint64_t rng = 0x541904AABBCCDDEEULL;
    const int nodes = 18;
    const int comms = 3;
    const int arcs_per_comm = 54;
    const int cap_rows = 30;
    const int m = nodes * comms + cap_rows; /* 54 + 30 = 84 */
    const int n = arcs_per_comm * comms + 18; /* 162 + 18 bypass = 180 */
    bld_init(b, m, n);

    int arc_u[54], arc_v[54];
    int idx = 0;
    /* Directed ring + multi-hop chords */
    for (int u = 0; u < nodes; u++) {
        arc_u[idx] = u; arc_v[idx] = (u + 1) % nodes; idx++;
        arc_u[idx] = u; arc_v[idx] = (u + 3) % nodes; idx++;
        arc_u[idx] = u; arc_v[idx] = (u + 7) % nodes; idx++;
    }

    double x_ref[180];
    for (int j = 0; j < n; j++) {
        b->lb[j] = 0.0;
        b->ub[j] = (j < 162) ? (6.0 + rand_uniform(&rng, 0.0, 8.0)) : 20.0;
        x_ref[j] = (j < 162) ? 2.5 : 1.0;
        b->c[j] = (j < 162) ? rand_uniform(&rng, 1.0, 15.0) : 25.0;
    }

    double net_bal[54];
    memset(net_bal, 0, sizeof(net_bal));

    /* Node-arc incidence rows for each commodity (equality!) */
    for (int k = 0; k < comms; k++) {
        for (int a = 0; a < arcs_per_comm; a++) {
            int col = k * arcs_per_comm + a;
            int ru = k * nodes + arc_u[a];
            int rv = k * nodes + arc_v[a];
            bld_add(b, ru, col, 1.0);
            bld_add(b, rv, col, -1.0);
            net_bal[ru] += x_ref[col];
            net_bal[rv] -= x_ref[col];
        }
    }
    /* High-cost elastic supply/demand arcs for guaranteed feasibility & non-redundancy */
    for (int u = 0; u < nodes; u++) {
        int col = 162 + u;
        int row = (u % comms) * nodes + u;
        bld_add(b, row, col, 1.0);
        net_bal[row] += x_ref[col];
    }
    for (int i = 0; i < nodes * comms; i++) {
        /* Make one row per commodity <= to eliminate linear dependence of incidence sum=0 */
        if (i % nodes == nodes - 1) {
            b->row_sense[i] = 0;
            b->b[i] = net_bal[i] + 5.0;
        } else {
            b->row_sense[i] = 2;
            b->b[i] = net_bal[i];
        }
    }

    /* Bundle capacity rows across all 3 commodities on first 30 arcs */
    for (int a = 0; a < cap_rows; a++) {
        int row = nodes * comms + a;
        double sum = 0.0;
        for (int k = 0; k < comms; k++) {
            int col = k * arcs_per_comm + a;
            bld_add(b, row, col, 1.0);
            sum += x_ref[col];
        }
        b->row_sense[row] = 0;
        b->b[row] = sum + rand_uniform(&rng, 1.5, 4.5);
    }
}

/* Instance 4: STOCFOR-style two-stage stochastic L-shaped LP (100 rows, 172 cols) */
static void gen_stocfor_lshaped(LpBuilder *b) {
    uint64_t rng = 0x570CF02112233445ULL;
    const int n1 = 22;     /* first-stage linking vars */
    const int m1 = 16;     /* first-stage constraints */
    const int S = 6;       /* scenarios */
    const int ms = 14;     /* rows per scenario */
    const int ns = 25;     /* vars per scenario */
    const int m = m1 + S * ms;   /* 100 */
    const int n = n1 + S * ns;   /* 172 */
    bld_init(b, m, n);

    double x_ref[172];
    for (int j = 0; j < n; j++) {
        b->lb[j] = 0.0;
        b->ub[j] = (j < n1) ? 20.0 : 15.0;
        x_ref[j] = (j < n1) ? 6.0 : 4.5;
        b->c[j] = (j < n1) ? rand_uniform(&rng, 1.5, 8.0) : (rand_uniform(&rng, -10.0, 9.0) / (double)S);
    }

    /* First-stage constraints */
    for (int i = 0; i < m1; i++) {
        double rhs = 0.0;
        for (int k = 0; k < 5; k++) {
            int j = (i * 2 + k * 3) % n1;
            double v = rand_uniform(&rng, 0.5, 2.5);
            bld_add(b, i, j, v);
            rhs += v * x_ref[j];
        }
        b->row_sense[i] = (i < 6) ? 2 : 0;
        b->b[i] = (i < 6) ? rhs : (rhs + rand_uniform(&rng, 2.0, 6.0));
    }

    /* Scenario blocks coupled to first-stage variables */
    for (int s = 0; s < S; s++) {
        int r0 = m1 + s * ms;
        int c0 = n1 + s * ns;
        for (int r = 0; r < ms; r++) {
            int row = r0 + r;
            double rhs = 0.0;
            /* Coupling to 2 first-stage vars */
            for (int k = 0; k < 2; k++) {
                int j1 = (r * 3 + s + k * 7) % n1;
                double v = -rand_uniform(&rng, 0.4, 1.4);
                bld_add(b, row, j1, v);
                rhs += v * x_ref[j1];
            }
            /* Local second-stage recourse vars */
            for (int k = 0; k < 5; k++) {
                int j2 = c0 + ((r * 2 + k * 5) % ns);
                double v = rand_uniform(&rng, 0.6, 2.4);
                if (r < 6 && k == 1) v = -v;
                bld_add(b, row, j2, v);
                rhs += v * x_ref[j2];
            }
            if (r < 6) {
                b->row_sense[row] = 2;
                b->b[row] = rhs;
            } else if (r < 11) {
                b->row_sense[row] = 0;
                b->b[row] = rhs + rand_uniform(&rng, 1.5, 5.0);
            } else {
                b->row_sense[row] = 1;
                b->b[row] = rhs - rand_uniform(&rng, 1.0, 3.5);
            }
        }
    }
}

/* Instance 5: ISRAEL/BEACONFD-style denser portfolio & scheduling LP (68 rows, 124 cols) */
static void gen_israel_portfolio(LpBuilder *b) {
    uint64_t rng = 0x158AE19988776655ULL;
    const int m = 68, n = 124;
    bld_init(b, m, n);

    double x_ref[124];
    for (int j = 0; j < n; j++) {
        b->lb[j] = (j % 7 == 0) ? -2.0 : 0.0;
        b->ub[j] = 10.0 + rand_uniform(&rng, 0.0, 12.0);
        x_ref[j] = 3.0;
        b->c[j] = rand_uniform(&rng, -22.0, 14.0);
    }

    for (int i = 0; i < m; i++) {
        double rhs = 0.0;
        int deg = (i < 12) ? 14 : 9;
        for (int k = 0; k < deg; k++) {
            int j = (i * 7 + k * 11 + (k * k)) % n;
            double v = rand_uniform(&rng, 0.25, 3.0);
            if (k % 3 == 0) v = -v;
            bld_add(b, i, j, v);
            rhs += v * x_ref[j];
        }
        int anchor = i % n;
        bld_add(b, i, anchor, 2.0);
        rhs += 2.0 * x_ref[anchor];

        if (i < 16) {
            b->row_sense[i] = 2;
            b->b[i] = rhs;
        } else if (i < 50) {
            b->row_sense[i] = 0;
            b->b[i] = rhs + rand_uniform(&rng, 2.0, 9.0);
        } else {
            b->row_sense[i] = 1;
            b->b[i] = rhs - rand_uniform(&rng, 1.5, 6.0);
        }
    }
}

void build_netlib_instance(int idx, LpModel *out_orig, LpModel *out_scaled) {
    LpBuilder b;
    switch (idx) {
        case 0: gen_afiro_refinery(&b); break;
        case 1: gen_scagr_staircase(&b); break;
        case 2: gen_brandy_blend(&b); break;
        case 3: gen_ship04_multicomm(&b); break;
        case 4: gen_stocfor_lshaped(&b); break;
        default: gen_israel_portfolio(&b); break;
    }
    bld_finalize(&b, out_orig);
    lp_clone(out_orig, out_scaled);
    lp_apply_ruiz_scaling(out_scaled);
}
