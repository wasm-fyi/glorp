#include "isam2.h"
#include "glorp_shim.h"
#include <string.h>

/* -------------------------------------------------------------------------
 * Incremental Subgraph Minimum-Degree Ordering, Householder QR Elimination,
 * and Kaess Bayes-Tree Chordal Clique Formation + Orphan Re-Attachment
 * ------------------------------------------------------------------------- */

/* Temporary variable-elimination factor during affected subgraph QR */
typedef struct {
    int32_t vars[ISAM_MAX_SEP_VARS];
    int32_t n_vars;
    int32_t rows;
    int32_t total_cols; /* sum of variable DOFs */
    double *a;          /* rows x total_cols */
    double *b;          /* rows */
    uint8_t active;
} TempFactor;

typedef struct {
    int32_t var_id;
    int32_t sep_vars[ISAM_MAX_SEP_VARS];
    int32_t n_sep;
    int32_t f_dim;
    int32_t s_dim;
    double *r_mat;      /* f_dim x f_dim */
    double *s_mat;      /* f_dim x s_dim */
    double *rhs;        /* f_dim */
    double *marg_mat;   /* s_dim x s_dim (stored on clique for future orphan detachments) */
    double *marg_rhs;   /* s_dim */
} ElimCond;

/* Tail-call recursive dense Householder QR over columns [0 .. elim_cols-1] */
typedef struct {
    double *aug;      /* m_rows x stride ([A_F | A_S | b]) */
    int32_t m_rows;
    int32_t stride;
    int32_t elim_cols;
    double *v_buf;
} QRCtx;

static void qr_step_tail(const QRCtx *ctx, int32_t k);

__attribute__((noinline))
static void qr_reflect_col(const QRCtx *ctx, int32_t k) {
    int32_t m = ctx->m_rows;
    int32_t stride = ctx->stride;
    double *aug = ctx->aug;
    double *v = ctx->v_buf;

    double norm2 = 0.0;
    for (int32_t r = k; r < m; r++) {
        double val = aug[r * stride + k];
        v[r - k] = val;
        norm2 += val * val;
    }

    if (norm2 > 1e-22) {
        double norm = sqrt(norm2);
        double x0 = v[0];
        double alpha = (x0 >= 0.0) ? -norm : norm;
        v[0] = x0 - alpha;
        double vnorm2 = norm2 - x0 * x0 + v[0] * v[0];
        if (vnorm2 > 1e-24) {
            double beta = 2.0 / vnorm2;
            aug[k * stride + k] = alpha;
            for (int32_t r = k + 1; r < m; r++) {
                aug[r * stride + k] = 0.0;
            }
            relaxed_householder_apply(aug, stride, m, k, k + 1, stride, v, beta);
        }
    }

    __attribute__((musttail))
    return qr_step_tail(ctx, k + 1);
}

__attribute__((noinline))
static void qr_step_tail(const QRCtx *ctx, int32_t k) {
    if (k >= ctx->elim_cols || k >= ctx->m_rows) return;
    __attribute__((musttail))
    return qr_reflect_col(ctx, k);
}

/* Full Householder QR on an m_rows x (cols+1) augmented matrix for all min(m_rows, cols) columns */
static void householder_qr_full(double *aug, int32_t m_rows, int32_t stride, int32_t elim_cols, double *v_buf) {
    QRCtx ctx;
    ctx.aug = aug;
    ctx.m_rows = m_rows;
    ctx.stride = stride;
    ctx.elim_cols = elim_cols;
    ctx.v_buf = v_buf;
    qr_step_tail(&ctx, 0);
}

static bool has_var(const int32_t *arr, int32_t n, int32_t v) {
    for (int32_t i = 0; i < n; i++) {
        if (arr[i] == v) return true;
    }
    return false;
}

static int32_t find_var(const int32_t *arr, int32_t n, int32_t v) {
    for (int32_t i = 0; i < n; i++) {
        if (arr[i] == v) return i;
    }
    return -1;
}

void isam2_reeliminate_affected(ISAM2Solver *s,
                                const int32_t *aff_vars, int32_t n_aff,
                                const int32_t *orphan_cids, int32_t n_orphans) {
    if (n_aff <= 0) return;

    /* Mark affected variable lookup table */
    uint8_t is_aff[ISAM_MAX_VARS];
    memset(is_aff, 0, sizeof(is_aff));
    for (int32_t i = 0; i < n_aff; i++) {
        is_aff[aff_vars[i]] = 1;
    }

    /* 1. Build temporary linear factor list for the affected subgraph */
    int32_t max_tf = s->factor_count + n_orphans + n_aff + 16;
    TempFactor *tf = (TempFactor *)glorp_malloc((size_t)max_tf * sizeof(TempFactor));
    if (!tf) return;
    int32_t n_tf = 0;

    /* 1a. Add all active SLAM factors touching any affected variable */
    for (int32_t fi = 0; fi < s->factor_count; fi++) {
        SlamFactor *f = &s->factors[fi];
        bool touches = is_aff[f->v0] || (f->v1 >= 0 && is_aff[f->v1]);
        if (!touches) continue;
        if (!f->lin_valid) factor_linearize(s, f);

        TempFactor *t = &tf[n_tf++];
        t->active = 1;
        t->rows = f->rows;
        t->n_vars = 0;
        t->total_cols = 0;
        if (is_aff[f->v0]) {
            t->vars[t->n_vars++] = f->v0;
            t->total_cols += f->d0;
        }
        if (f->v1 >= 0 && is_aff[f->v1]) {
            t->vars[t->n_vars++] = f->v1;
            t->total_cols += f->d1;
        }
        if (t->n_vars == 0) {
            n_tf--;
            continue;
        }

        t->a = (double *)glorp_malloc((size_t)(t->rows * t->total_cols) * sizeof(double));
        t->b = (double *)glorp_malloc((size_t)t->rows * sizeof(double));
        if (!t->a || !t->b) return;

        for (int32_t r = 0; r < t->rows; r++) {
            t->b[r] = f->b[r];
            int32_t c_off = 0;
            if (is_aff[f->v0]) {
                for (int32_t c = 0; c < f->d0; c++) {
                    t->a[r * t->total_cols + c_off + c] = f->a0[r * f->d0 + c];
                }
                c_off += f->d0;
            }
            if (f->v1 >= 0 && is_aff[f->v1]) {
                for (int32_t c = 0; c < f->d1; c++) {
                    t->a[r * t->total_cols + c_off + c] = f->a1[r * f->d1 + c];
                }
            }
        }
    }

    /* 1b. Add cached separator marginal factors from untouched orphan subtrees */
    for (int32_t oi = 0; oi < n_orphans; oi++) {
        int32_t ocid = orphan_cids[oi];
        OrphanFactor *om = &s->clique_marginals[ocid];
        if (om->s_dim <= 0 || om->n_sep_vars <= 0 || !om->mat) continue;

        TempFactor *t = &tf[n_tf++];
        t->active = 1;
        t->rows = om->s_dim;
        t->n_vars = om->n_sep_vars;
        t->total_cols = om->s_dim;
        for (int32_t k = 0; k < om->n_sep_vars; k++) {
            t->vars[k] = om->sep_vars[k];
        }
        t->a = (double *)glorp_malloc((size_t)(t->rows * t->total_cols) * sizeof(double));
        t->b = (double *)glorp_malloc((size_t)t->rows * sizeof(double));
        if (!t->a || !t->b) return;
        memcpy(t->a, om->mat, (size_t)(t->rows * t->total_cols) * sizeof(double));
        memcpy(t->b, om->rhs, (size_t)t->rows * sizeof(double));
    }

    /* 2. Minimum-degree elimination ordering over affected variables */
    ElimCond *conds = (ElimCond *)glorp_malloc((size_t)n_aff * sizeof(ElimCond));
    if (!conds) return;
    int32_t elim_order[ISAM_MAX_SUB_VARS];
    uint8_t eliminated[ISAM_MAX_VARS];
    memset(eliminated, 0, sizeof(eliminated));

    double *v_buf = (double *)glorp_malloc((size_t)(ISAM_MAX_SUB_DOFS * 2) * sizeof(double));
    if (!v_buf) return;

    for (int32_t step = 0; step < n_aff; step++) {
        /* Choose uneliminated affected variable with smallest active neighbor fill-in degree */
        int32_t best_v = -1;
        int32_t best_deg = 1000000;
        for (int32_t i = 0; i < n_aff; i++) {
            int32_t v = aff_vars[i];
            if (eliminated[v]) continue;
            int32_t deg = 0;
            uint8_t seen[ISAM_MAX_VARS];
            memset(seen, 0, sizeof(seen));
            for (int32_t fi = 0; fi < n_tf; fi++) {
                if (!tf[fi].active) continue;
                if (!has_var(tf[fi].vars, tf[fi].n_vars, v)) continue;
                for (int32_t k = 0; k < tf[fi].n_vars; k++) {
                    int32_t u = tf[fi].vars[k];
                    if (u != v && !eliminated[u] && !seen[u]) {
                        seen[u] = 1;
                        deg++;
                    }
                }
            }
            /* Slight preference to eliminate landmarks before poses (Schur-like sparsity!) */
            int32_t score = deg * 4 + (s->vars[v].kind == VAR_POSE2 ? 1 : 0);
            if (score < best_deg) {
                best_deg = score;
                best_v = v;
            }
        }
        if (best_v < 0) break;
        eliminated[best_v] = 1;
        elim_order[step] = best_v;

        /* Gather all active factors involving best_v and build separator set */
        ElimCond *ec = &conds[step];
        ec->var_id = best_v;
        ec->n_sep = 0;
        ec->f_dim = s->vars[best_v].dof;
        ec->s_dim = 0;

        int32_t total_rows = 0;
        for (int32_t fi = 0; fi < n_tf; fi++) {
            if (!tf[fi].active) continue;
            if (!has_var(tf[fi].vars, tf[fi].n_vars, best_v)) continue;
            total_rows += tf[fi].rows;
            for (int32_t k = 0; k < tf[fi].n_vars; k++) {
                int32_t u = tf[fi].vars[k];
                if (u != best_v && !eliminated[u] && !has_var(ec->sep_vars, ec->n_sep, u)) {
                    if (ec->n_sep < ISAM_MAX_SEP_VARS) {
                        ec->sep_vars[ec->n_sep++] = u;
                        ec->s_dim += s->vars[u].dof;
                    }
                }
            }
        }

        /* Add weak Tikhonov regularization rows on frontal var for guaranteed full rank */
        int32_t m_rows = total_rows + ec->f_dim;
        int32_t total_cols = ec->f_dim + ec->s_dim;
        int32_t stride = total_cols + 1; /* +1 for RHS column */

        double *aug = (double *)glorp_malloc((size_t)(m_rows * stride) * sizeof(double));
        if (!aug) return;
        memset(aug, 0, (size_t)(m_rows * stride) * sizeof(double));

        /* Compute column offsets for separator variables */
        int32_t sep_col_off[ISAM_MAX_SEP_VARS];
        int32_t cur_c = ec->f_dim;
        for (int32_t k = 0; k < ec->n_sep; k++) {
            sep_col_off[k] = cur_c;
            cur_c += s->vars[ec->sep_vars[k]].dof;
        }

        /* Assemble rows from all touching factors & deactivate them */
        int32_t row_off = 0;
        for (int32_t fi = 0; fi < n_tf; fi++) {
            if (!tf[fi].active) continue;
            if (!has_var(tf[fi].vars, tf[fi].n_vars, best_v)) continue;
            TempFactor *t = &tf[fi];
            t->active = 0;

            int32_t src_col_off = 0;
            for (int32_t k = 0; k < t->n_vars; k++) {
                int32_t u = t->vars[k];
                int32_t udof = s->vars[u].dof;
                int32_t dst_col = -1;
                if (u == best_v) {
                    dst_col = 0;
                } else {
                    int32_t si = find_var(ec->sep_vars, ec->n_sep, u);
                    if (si >= 0) dst_col = sep_col_off[si];
                }
                if (dst_col >= 0) {
                    for (int32_t r = 0; r < t->rows; r++) {
                        for (int32_t d = 0; d < udof; d++) {
                            aug[(row_off + r) * stride + dst_col + d] +=
                                t->a[r * t->total_cols + src_col_off + d];
                        }
                    }
                }
                src_col_off += udof;
            }
            for (int32_t r = 0; r < t->rows; r++) {
                aug[(row_off + r) * stride + total_cols] = t->b[r];
            }
            row_off += t->rows;
        }

        /* Tiny Levenberg-style damping prior row (1e-4) to avoid rank deficiency on underconstrained landmarks */
        for (int32_t d = 0; d < ec->f_dim; d++) {
            aug[(row_off + d) * stride + d] = 1e-3;
        }

        /* Householder QR factorization over frontal + separator columns */
        int32_t qr_cols = total_cols < m_rows ? total_cols : m_rows;
        householder_qr_full(aug, m_rows, stride, qr_cols, v_buf);

        /* Extract upper-triangular conditional Gaussian P(best_v | sep_vars): [R | S | d] */
        ec->r_mat = (double *)glorp_malloc((size_t)(ec->f_dim * ec->f_dim) * sizeof(double));
        ec->s_mat = (double *)glorp_malloc((size_t)(ec->f_dim * (ec->s_dim > 0 ? ec->s_dim : 1)) * sizeof(double));
        ec->rhs   = (double *)glorp_malloc((size_t)ec->f_dim * sizeof(double));
        if (!ec->r_mat || !ec->s_mat || !ec->rhs) return;

        for (int32_t r = 0; r < ec->f_dim; r++) {
            for (int32_t c = 0; c < ec->f_dim; c++) {
                ec->r_mat[r * ec->f_dim + c] = (c >= r) ? aug[r * stride + c] : 0.0;
            }
            for (int32_t c = 0; c < ec->s_dim; c++) {
                ec->s_mat[r * ec->s_dim + c] = aug[r * stride + ec->f_dim + c];
            }
            ec->rhs[r] = aug[r * stride + total_cols];
        }

        /* Extract new marginal separator factor on sep_vars (rows f_dim .. f_dim + s_dim - 1) */
        ec->marg_mat = NULL;
        ec->marg_rhs = NULL;
        if (ec->n_sep > 0 && ec->s_dim > 0) {
            int32_t m_rem = m_rows - ec->f_dim;
            int32_t keep_rows = ec->s_dim < m_rem ? ec->s_dim : m_rem;
            if (keep_rows > 0 && n_tf < max_tf) {
                double *mmat = (double *)glorp_malloc((size_t)(ec->s_dim * ec->s_dim) * sizeof(double));
                double *mrhs = (double *)glorp_malloc((size_t)ec->s_dim * sizeof(double));
                if (!mmat || !mrhs) return;
                memset(mmat, 0, (size_t)(ec->s_dim * ec->s_dim) * sizeof(double));
                memset(mrhs, 0, (size_t)ec->s_dim * sizeof(double));

                for (int32_t r = 0; r < keep_rows; r++) {
                    for (int32_t c = r; c < ec->s_dim; c++) {
                        mmat[r * ec->s_dim + c] = aug[(ec->f_dim + r) * stride + ec->f_dim + c];
                    }
                    mrhs[r] = aug[(ec->f_dim + r) * stride + total_cols];
                }
                ec->marg_mat = mmat;
                ec->marg_rhs = mrhs;

                /* Push marginal factor back into active elimination pool */
                TempFactor *nf = &tf[n_tf++];
                nf->active = 1;
                nf->rows = ec->s_dim;
                nf->n_vars = ec->n_sep;
                nf->total_cols = ec->s_dim;
                for (int32_t k = 0; k < ec->n_sep; k++) nf->vars[k] = ec->sep_vars[k];
                nf->a = mmat;
                nf->b = mrhs;
            }
        }
        glorp_free(aug);
    }

    glorp_free(v_buf);
    for (int32_t fi = 0; fi < n_tf; fi++) {
        /* Only free initial TempFactors whose buffers aren't owned by conds[step].marg_* */
        bool owned_by_cond = false;
        for (int32_t st = 0; st < n_aff; st++) {
            if (conds[st].marg_mat == tf[fi].a) {
                owned_by_cond = true;
                break;
            }
        }
        if (!owned_by_cond) {
            glorp_free(tf[fi].a);
            glorp_free(tf[fi].b);
        }
    }
    glorp_free(tf);

    /* 3. Construct GC Bayes Tree in reverse elimination order (root = last eliminated variable!) */
    int32_t var_to_cid[ISAM_MAX_VARS];
    for (int32_t i = 0; i < ISAM_MAX_VARS; i++) var_to_cid[i] = -1;

    int32_t root_cid = -1;
    for (int32_t step = n_aff - 1; step >= 0; step--) {
        ElimCond *ec = &conds[step];
        /* Parent clique = earliest-eliminated separator variable already placed in the Bayes Tree */
        int32_t parent_cid = -1;
        int32_t min_elim_pos = 1000000;
        for (int32_t k = 0; k < ec->n_sep; k++) {
            int32_t sv = ec->sep_vars[k];
            if (var_to_cid[sv] >= 0) {
                /* Find position of sv in elim_order (smaller step = eliminated earlier = lower in tree) */
                for (int32_t p = step + 1; p < n_aff; p++) {
                    if (elim_order[p] == sv && p < min_elim_pos) {
                        min_elim_pos = p;
                        parent_cid = var_to_cid[sv];
                        break;
                    }
                }
            }
        }
        if (parent_cid < 0 && root_cid >= 0) {
            parent_cid = root_cid;
        }

        int32_t f_id = ec->var_id;
        int32_t cid = gc_bt_create_clique(
            parent_cid,
            &f_id, 1,
            ec->sep_vars, ec->n_sep,
            ec->r_mat, ec->s_mat, ec->rhs,
            ec->f_dim, ec->s_dim
        );
        if (cid < 0) return;

        if (root_cid < 0) root_cid = cid;
        var_to_cid[f_id] = cid;

        /* Cache separator marginal factor on this clique in case it becomes an orphan subtree later */
        OrphanFactor *om = &s->clique_marginals[cid];
        om->clique_id = cid;
        om->n_sep_vars = ec->n_sep;
        om->s_dim = ec->s_dim;
        for (int32_t k = 0; k < ec->n_sep; k++) om->sep_vars[k] = ec->sep_vars[k];
        if (ec->marg_mat && ec->s_dim > 0) {
            size_t msz = (size_t)(ec->s_dim * ec->s_dim) * sizeof(double);
            size_t rsz = (size_t)ec->s_dim * sizeof(double);
            om->mat = (double *)glorp_malloc(msz);
            om->rhs = (double *)glorp_malloc(rsz);
            if (om->mat && om->rhs) {
                memcpy(om->mat, ec->marg_mat, msz);
                memcpy(om->rhs, ec->marg_rhs, rsz);
            }
        } else {
            om->mat = NULL;
            om->rhs = NULL;
        }
    }

    /* 4. Re-attach untouched orphan GC subtrees under their separator's lowest new parent clique */
    int32_t sep_buf[ISAM_MAX_SEP_VARS];
    for (int32_t oi = 0; oi < n_orphans; oi++) {
        int32_t ocid = orphan_cids[oi];
        int32_t n_sep = gc_bt_get_clique_sep(ocid, sep_buf);
        int32_t target_parent = root_cid;
        int32_t min_pos = 1000000;
        for (int32_t k = 0; k < n_sep; k++) {
            int32_t sv = sep_buf[k];
            if (var_to_cid[sv] >= 0) {
                for (int32_t p = 0; p < n_aff; p++) {
                    if (elim_order[p] == sv && p < min_pos) {
                        min_pos = p;
                        target_parent = var_to_cid[sv];
                        break;
                    }
                }
            }
        }
        gc_bt_reattach_orphan(ocid, target_parent);
    }

    for (int32_t st = 0; st < n_aff; st++) {
        glorp_free(conds[st].r_mat);
        glorp_free(conds[st].s_mat);
        glorp_free(conds[st].rhs);
        glorp_free(conds[st].marg_mat);
        glorp_free(conds[st].marg_rhs);
    }
    glorp_free(conds);
}
