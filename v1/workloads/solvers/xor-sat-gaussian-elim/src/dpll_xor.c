#include "xor_sat.h"
#include <string.h>

typedef struct {
    const XorCnfProblem *prob;
    int8_t assign[MAX_VARS]; /* -1 unassigned, 0 false, 1 true */
    int trail[MAX_VARS];
    int trail_len;
    uint16_t var_score[MAX_VARS];
    SolveStats stats;
} DpllContext;

static bool enqueue_var(DpllContext *ctx, int v, int8_t val, int *queue, int *q_tail) {
    if (ctx->assign[v] >= 0) {
        return ctx->assign[v] == val;
    }
    ctx->assign[v] = val;
    ctx->trail[ctx->trail_len++] = v;
    queue[(*q_tail)++] = v;
    return true;
}

static bool propagate_coupled(DpllContext *ctx, Gf2Matrix *mat) {
    int queue[MAX_VARS];
    int q_head = 0;
    int q_tail = 0;

    /* Initial pass over unit CNF clauses & GF(2) matrix */
    for (int c = 0; c < ctx->prob->n_clauses; c++) {
        const CnfClause *cl = &ctx->prob->clauses[c];
        int false_cnt = 0;
        int sat = 0;
        int un_lit = 0;
        for (int k = 0; k < cl->len; k++) {
            int16_t lit = cl->lits[k];
            int v = (lit > 0 ? lit : -lit) - 1;
            int8_t want = lit > 0 ? 1 : 0;
            if (ctx->assign[v] < 0) {
                un_lit = lit;
            } else if (ctx->assign[v] == want) {
                sat = 1;
                break;
            } else {
                false_cnt++;
            }
        }
        if (sat) continue;
        if (false_cnt == cl->len) return false;
        if (false_cnt == cl->len - 1) {
            int v = (un_lit > 0 ? un_lit : -un_lit) - 1;
            int8_t val = un_lit > 0 ? 1 : 0;
            if (!enqueue_var(ctx, v, val, queue, &q_tail)) return false;
            ctx->stats.cnf_props++;
        }
    }

    int unit_vars[MAX_VARS];
    int8_t unit_vals[MAX_VARS];

    for (;;) {
        /* 1. Exhaust CNF unit propagation */
        while (q_head < q_tail) {
            q_head++;
            for (int c = 0; c < ctx->prob->n_clauses; c++) {
                const CnfClause *cl = &ctx->prob->clauses[c];
                int false_cnt = 0;
                int sat = 0;
                int un_lit = 0;
                for (int k = 0; k < cl->len; k++) {
                    int16_t lit = cl->lits[k];
                    int v = (lit > 0 ? lit : -lit) - 1;
                    int8_t want = lit > 0 ? 1 : 0;
                    if (ctx->assign[v] < 0) {
                        un_lit = lit;
                    } else if (ctx->assign[v] == want) {
                        sat = 1;
                        break;
                    } else {
                        false_cnt++;
                    }
                }
                if (sat) continue;
                if (false_cnt == cl->len) return false;
                if (false_cnt == cl->len - 1) {
                    int v = (un_lit > 0 ? un_lit : -un_lit) - 1;
                    int8_t val = un_lit > 0 ? 1 : 0;
                    if (!enqueue_var(ctx, v, val, queue, &q_tail)) return false;
                    ctx->stats.cnf_props++;
                }
            }
        }

        /* 2. Substitute assigned variables and run GF(2) Gaussian elimination */
        if (mat->n_rows == 0) break;
        gf2_substitute_assigned(mat, ctx->assign, ctx->prob->n_vars);
        int unit_cnt = 0;
        ctx->stats.gauss_runs++;
        if (gf2_rref_and_extract(mat, ctx->assign, unit_vals, unit_vars, &unit_cnt, &ctx->stats.row_xors) < 0) {
            return false;
        }
        if (unit_cnt == 0) break;

        for (int i = 0; i < unit_cnt; i++) {
            if (!enqueue_var(ctx, unit_vars[i], unit_vals[i], queue, &q_tail)) {
                return false;
            }
            ctx->stats.xor_props++;
        }
    }

    return true;
}

static int pick_branch_var(const DpllContext *ctx, const Gf2Matrix *mat) {
    int best_v = -1;
    int best_score = -1;

    /* Prefer unassigned variables participating in shortest unsatisfied CNF clauses or GF(2) rows */
    int dyn_score[MAX_VARS];
    for (int v = 0; v < ctx->prob->n_vars; v++) {
        dyn_score[v] = ctx->assign[v] < 0 ? (int)ctx->var_score[v] : -1;
    }

    for (int c = 0; c < ctx->prob->n_clauses; c++) {
        const CnfClause *cl = &ctx->prob->clauses[c];
        int sat = 0;
        int un_cnt = 0;
        for (int k = 0; k < cl->len; k++) {
            int16_t lit = cl->lits[k];
            int v = (lit > 0 ? lit : -lit) - 1;
            int8_t want = lit > 0 ? 1 : 0;
            if (ctx->assign[v] == want) { sat = 1; break; }
            if (ctx->assign[v] < 0) un_cnt++;
        }
        if (!sat && un_cnt == 2) {
            for (int k = 0; k < cl->len; k++) {
                int v = (cl->lits[k] > 0 ? cl->lits[k] : -cl->lits[k]) - 1;
                if (ctx->assign[v] < 0) dyn_score[v] += 16;
            }
        }
    }

    for (int r = 0; r < mat->n_rows; r++) {
        for (int w = 0; w < mat->n_words; w++) {
            uint64_t word = mat->rows[r].words[w];
            while (word) {
                int v = (w << 6) + __builtin_ctzll(word);
                if (v < ctx->prob->n_vars && ctx->assign[v] < 0) {
                    dyn_score[v] += 4;
                }
                word &= word - 1;
            }
        }
    }

    for (int v = 0; v < ctx->prob->n_vars; v++) {
        if (ctx->assign[v] < 0 && dyn_score[v] > best_score) {
            best_score = dyn_score[v];
            best_v = v;
        }
    }
    return best_v;
}

static bool dpll_search(DpllContext *ctx, const Gf2Matrix *in_mat) {
    Gf2Matrix mat;
    mat.n_rows = in_mat->n_rows;
    mat.n_words = in_mat->n_words;
    mat.rows = (XorRow *)glorp_malloc((size_t)(mat.n_rows > 0 ? mat.n_rows : 1) * sizeof(XorRow));
    if (mat.n_rows > 0) {
        memcpy(mat.rows, in_mat->rows, (size_t)mat.n_rows * sizeof(XorRow));
    }

    if (!propagate_coupled(ctx, &mat)) {
        ctx->stats.conflicts++;
        glorp_free(mat.rows);
        return false;
    }

    int branch_v = pick_branch_var(ctx, &mat);
    if (branch_v < 0) {
        ctx->stats.sat = true;
        for (int v = 0; v < ctx->prob->n_vars; v++) {
            ctx->stats.model[v] = (uint8_t)ctx->assign[v];
        }
        glorp_free(mat.rows);
        return true;
    }

    ctx->stats.decisions++;
    int saved_trail = ctx->trail_len;
    int8_t saved_assign[MAX_VARS];
    memcpy(saved_assign, ctx->assign, (size_t)ctx->prob->n_vars);

    for (int8_t try_val = 0; try_val <= 1; try_val++) {
        memcpy(ctx->assign, saved_assign, (size_t)ctx->prob->n_vars);
        ctx->trail_len = saved_trail;
        ctx->assign[branch_v] = try_val;
        ctx->trail[ctx->trail_len++] = branch_v;

        if (dpll_search(ctx, &mat)) {
            glorp_free(mat.rows);
            return true;
        }
    }

    memcpy(ctx->assign, saved_assign, (size_t)ctx->prob->n_vars);
    ctx->trail_len = saved_trail;
    glorp_free(mat.rows);
    return false;
}

SolveStats solve_xor_cnf(const XorCnfProblem *prob) {
    DpllContext ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.prob = prob;
    for (int v = 0; v < prob->n_vars; v++) {
        ctx.assign[v] = -1;
    }
    for (int c = 0; c < prob->n_clauses; c++) {
        for (int k = 0; k < prob->clauses[c].len; k++) {
            int16_t lit = prob->clauses[c].lits[k];
            int v = (lit > 0 ? lit : -lit) - 1;
            ctx.var_score[v]++;
        }
    }

    Gf2Matrix root_mat;
    root_mat.n_rows = prob->n_xors;
    root_mat.n_words = prob->n_words;
    root_mat.rows = prob->xors;

    (void)dpll_search(&ctx, &root_mat);
    return ctx.stats;
}

bool verify_xor_cnf_model(const XorCnfProblem *prob, const uint8_t *model) {
    for (int c = 0; c < prob->n_clauses; c++) {
        const CnfClause *cl = &prob->clauses[c];
        bool sat = false;
        for (int k = 0; k < cl->len; k++) {
            int16_t lit = cl->lits[k];
            int v = (lit > 0 ? lit : -lit) - 1;
            uint8_t want = lit > 0 ? 1 : 0;
            if (model[v] == want) {
                sat = true;
                break;
            }
        }
        if (!sat) return false;
    }

    for (int r = 0; r < prob->n_xors; r++) {
        const XorRow *row = &prob->xors[r];
        uint8_t acc = 0;
        for (int w = 0; w < prob->n_words; w++) {
            uint64_t word = row->words[w];
            while (word) {
                int v = (w << 6) + __builtin_ctzll(word);
                acc ^= (model[v] & 1);
                word &= word - 1;
            }
        }
        if (acc != row->rhs) return false;
    }
    return true;
}
