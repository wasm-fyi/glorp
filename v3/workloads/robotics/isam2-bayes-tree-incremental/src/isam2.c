#include "isam2.h"
#include "glorp_shim.h"
#include <string.h>

void isam2_init(ISAM2Solver *s) {
    memset(s, 0, sizeof(ISAM2Solver));
    s->max_cliques = ISAM_MAX_CLIQUES;
    s->clique_marginals = (OrphanFactor *)glorp_calloc((size_t)ISAM_MAX_CLIQUES, sizeof(OrphanFactor));
    s->beta_relin = 0.08;
    s->beta_backsub = 1e-3;
    s->relin_skip = 3;
    gc_bt_reset(ISAM_MAX_CLIQUES, ISAM_MAX_VARS);
}

int32_t isam2_add_var(ISAM2Solver *s, VarKind kind, const double init_val[3]) {
    if (s->var_count >= ISAM_MAX_VARS) return -1;
    int32_t id = s->var_count++;
    SlamVar *v = &s->vars[id];
    v->kind = kind;
    v->dof = (kind == VAR_POSE2) ? 3 : 2;
    v->scalar_off = s->total_dofs;
    v->theta[0] = init_val[0];
    v->theta[1] = init_val[1];
    v->theta[2] = (kind == VAR_POSE2) ? wrap_pi(init_val[2]) : 0.0;
    v->active = 1;

    s->layouts[id].offset = v->scalar_off;
    s->layouts[id].dof = v->dof;
    for (int d = 0; d < v->dof; d++) {
        s->delta[v->scalar_off + d] = 0.0;
    }
    s->total_dofs += v->dof;
    return id;
}

int32_t isam2_add_prior(ISAM2Solver *s, int32_t v0, const double meas[3], const double sig[3]) {
    if (s->factor_count >= ISAM_MAX_FACTORS) return -1;
    int32_t id = s->factor_count++;
    SlamFactor *f = &s->factors[id];
    memset(f, 0, sizeof(SlamFactor));
    f->kind = FAC_PRIOR_POSE;
    f->v0 = v0;
    f->v1 = -1;
    for (int i = 0; i < 3; i++) {
        f->meas[i] = meas[i];
        f->sqrt_info[i] = 1.0 / sig[i];
    }
    f->huber_delta = 0.0;
    f->lin_valid = 0;
    return id;
}

int32_t isam2_add_between(ISAM2Solver *s, int32_t v0, int32_t v1, const double meas[3], const double sig[3], double huber) {
    if (s->factor_count >= ISAM_MAX_FACTORS) return -1;
    int32_t id = s->factor_count++;
    SlamFactor *f = &s->factors[id];
    memset(f, 0, sizeof(SlamFactor));
    f->kind = FAC_BETWEEN_POSE;
    f->v0 = v0;
    f->v1 = v1;
    for (int i = 0; i < 3; i++) {
        f->meas[i] = meas[i];
        f->sqrt_info[i] = 1.0 / sig[i];
    }
    f->huber_delta = huber;
    f->lin_valid = 0;
    return id;
}

int32_t isam2_add_landmark_obs(ISAM2Solver *s, int32_t pose_v, int32_t lm_v, double mx, double my, double sig, double huber) {
    if (s->factor_count >= ISAM_MAX_FACTORS) return -1;
    int32_t id = s->factor_count++;
    SlamFactor *f = &s->factors[id];
    memset(f, 0, sizeof(SlamFactor));
    f->kind = FAC_LANDMARK_OBS;
    f->v0 = pose_v;
    f->v1 = lm_v;
    f->meas[0] = mx;
    f->meas[1] = my;
    f->sqrt_info[0] = 1.0 / sig;
    f->sqrt_info[1] = 1.0 / sig;
    f->huber_delta = huber;
    f->lin_valid = 0;
    return id;
}

void isam2_update(ISAM2Solver *s, const int32_t *new_factors, int32_t n_new_fac,
                  const int32_t *new_vars, int32_t n_new_vars) {
    s->step_counter++;

    uint8_t marked_var[ISAM_MAX_VARS];
    memset(marked_var, 0, sizeof(marked_var));

    /* 1. Fluid relinearization check every relin_skip steps */
    if ((s->step_counter % s->relin_skip) == 0) {
        for (int32_t vid = 0; vid < s->var_count; vid++) {
            SlamVar *v = &s->vars[vid];
            double max_d = 0.0;
            for (int d = 0; d < v->dof; d++) {
                double a = fabs(s->delta[v->scalar_off + d]);
                if (a > max_d) max_d = a;
            }
            if (max_d > s->beta_relin) {
                /* Fold incremental delta into linearization point Theta */
                for (int d = 0; d < v->dof; d++) {
                    v->theta[d] += s->delta[v->scalar_off + d];
                    s->delta[v->scalar_off + d] = 0.0;
                }
                if (v->kind == VAR_POSE2) {
                    v->theta[2] = wrap_pi(v->theta[2]);
                }
                marked_var[vid] = 1;
                s->total_relin_vars++;

                /* Invalidate cached linearization for all factors touching vid */
                for (int32_t fi = 0; fi < s->factor_count; fi++) {
                    SlamFactor *f = &s->factors[fi];
                    if (f->v0 == vid || f->v1 == vid) {
                        f->lin_valid = 0;
                        marked_var[f->v0] = 1;
                        if (f->v1 >= 0) marked_var[f->v1] = 1;
                    }
                }
            }
        }
    }

    /* 2. Mark all variables touched by newly added factors */
    for (int32_t i = 0; i < n_new_fac; i++) {
        SlamFactor *f = &s->factors[new_factors[i]];
        marked_var[f->v0] = 1;
        if (f->v1 >= 0) marked_var[f->v1] = 1;
    }

    /* 3. Climb GC Bayes Tree from every affected existing variable to root */
    for (int32_t vid = 0; vid < s->var_count; vid++) {
        if (marked_var[vid]) {
            gc_bt_mark_var_affected(vid);
        }
    }

    /* 4. Detach affected top-of-tree cliques & preserve untouched orphan GC subtrees */
    int32_t aff_vars[ISAM_MAX_SUB_VARS];
    int32_t orphan_cids[ISAM_MAX_SUB_VARS];
    int32_t counts[2] = { 0, 0 };
    gc_bt_detach_affected(aff_vars, orphan_cids, counts);

    int32_t n_aff = counts[0];
    int32_t n_orphans = counts[1];

    /* Add newly introduced variables (not yet in any clique) to the affected elimination set */
    uint8_t in_aff[ISAM_MAX_VARS];
    memset(in_aff, 0, sizeof(in_aff));
    for (int32_t i = 0; i < n_aff; i++) in_aff[aff_vars[i]] = 1;

    for (int32_t i = 0; i < n_new_vars; i++) {
        int32_t v = new_vars[i];
        if (v >= 0 && !in_aff[v] && n_aff < ISAM_MAX_SUB_VARS) {
            aff_vars[n_aff++] = v;
            in_aff[v] = 1;
        }
    }

    s->total_affected_vars += n_aff;

    /* 5. Re-eliminate ONLY the affected subgraph + orphan separator factors into new GC cliques */
    isam2_reeliminate_affected(s, aff_vars, n_aff, orphan_cids, n_orphans);

    /* 6. Partial top-down back-substitution through GC Bayes Tree (early-stopping on unchanged subtrees) */
    gc_bt_partial_backsub(s->delta, s->layouts, s->beta_backsub);
}
