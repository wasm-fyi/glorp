#include "hoare.hpp"

static void emit_vc(int32_t vc, VCReport *rep) {
    int32_t split[16];
    int32_t simp = gc_fol_simplify(vc);
    int32_t n = gc_fol_split_conj(simp, split, 16);
    rep->split_subgoals += n;
    for (int32_t i = 0; i < n; i++) {
        int32_t sg = gc_fol_simplify(split[i]);
        if (gc_fol_is_true(sg)) rep->simplified_tautologies++;
        if (rep->num_obligations < 64) {
            rep->obligations[rep->num_obligations++] = sg;
        }
    }
}

static int32_t wp_stmt(const Stmt *s, int32_t post, VCReport *rep) {
    if (!s) return post;
    switch (s->kind) {
        case S_SKIP:
            return post;
        case S_ASSIGN:
            return gc_fol_subst(post, s->var_id, s->term_id);
        case S_SEQ: {
            int32_t mid = wp_stmt(s->b, post, rep);
            return wp_stmt(s->a, mid, rep);
        }
        case S_IF: {
            int32_t wt = wp_stmt(s->a, post, rep);
            int32_t wf = wp_stmt(s->b, post, rep);
            int32_t c1 = gc_fol_bin(FB_IMP, s->cond_fol, wt);
            int32_t c2 = gc_fol_bin(FB_IMP, gc_fol_not(s->cond_fol), wf);
            return gc_fol_bin(FB_AND, c1, c2);
        }
        case S_WHILE: {
            /* Consecution: (I && cond) -> wp(body, I) */
            int32_t body_wp = wp_stmt(s->a, s->inv_fol, rep);
            int32_t consec = gc_fol_bin(FB_IMP, gc_fol_bin(FB_AND, s->inv_fol, s->cond_fol), body_wp);
            emit_vc(consec, rep);

            /* Loop Exit: (I && !cond) -> post */
            int32_t exit_vc = gc_fol_bin(FB_IMP, gc_fol_bin(FB_AND, s->inv_fol, gc_fol_not(s->cond_fol)), post);
            emit_vc(exit_vc, rep);

            /* Weakest precondition before while is the loop invariant I */
            return s->inv_fol;
        }
        case S_ASSERT:
            return gc_fol_bin(FB_AND, s->inv_fol, post);
    }
    return post;
}

void generate_vcs(const HoareProc *proc, VCReport *report) {
    report->num_obligations = 0;
    report->simplified_tautologies = 0;
    report->split_subgoals = 0;

    int32_t wp = wp_stmt(proc->body, proc->post_fol, report);
    int32_t top_vc = gc_fol_bin(FB_IMP, proc->pre_fol, wp);
    emit_vc(top_vc, report);
    report->gc_nodes = gc_fol_node_count();
}
