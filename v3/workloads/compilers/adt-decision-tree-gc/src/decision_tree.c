#include "pattern.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Wait: clean up unused $run_dt in gc_eval.wat? No, let's check stack in $follow_occ carefully! */

static Pat *mk_wild(void) {
    Pat *p = (Pat *)glorp_calloc(1u, sizeof(Pat));
    p->kind = PAT_WILD;
    p->value = -1;
    return p;
}

static Pat *mk_ctor0(CtorTag tag) {
    Pat *p = (Pat *)glorp_calloc(1u, sizeof(Pat));
    p->kind = PAT_CTOR;
    p->value = (int32_t)tag;
    p->arity = 0u;
    return p;
}

static Pat *mk_ctor1(CtorTag tag, Pat *a) {
    Pat *p = (Pat *)glorp_calloc(1u, sizeof(Pat));
    p->kind = PAT_CTOR;
    p->value = (int32_t)tag;
    p->arity = 1u;
    p->subs[0] = a;
    return p;
}

static Pat *mk_ctor2(CtorTag tag, Pat *a, Pat *b) {
    Pat *p = (Pat *)glorp_calloc(1u, sizeof(Pat));
    p->kind = PAT_CTOR;
    p->value = (int32_t)tag;
    p->arity = 2u;
    p->subs[0] = a;
    p->subs[1] = b;
    return p;
}

static uint32_t ctor_arity(CtorTag tag) {
    switch (tag) {
        case CTOR_NEG: return 1u;
        case CTOR_ADD:
        case CTOR_MUL:
        case CTOR_LET:
        case CTOR_CONS: return 2u;
        default: return 0u;
    }
}

static int pat_is_wild(const Pat *p) {
    return !p || p->kind == PAT_WILD;
}

/* Necessity + small-branching heuristic column selection (Maranget 2008) */
static uint32_t select_best_column(const PatMatrix *m) {
    uint32_t best_col = 0u;
    int32_t best_score = -1000000;
    for (uint32_t c = 0; c < m->ncols; c++) {
        int32_t score = 0;
        uint32_t seen_mask = 0u;
        uint32_t distinct = 0u;
        for (uint32_t r = 0; r < m->nrows; r++) {
            Pat *p = m->rows[r].pats[c];
            if (!pat_is_wild(p)) {
                score += (m->nrows - r) * 4;
                if (p->kind == PAT_CTOR) {
                    uint32_t bit = 1u << ((uint32_t)p->value & 31u);
                    if (!(seen_mask & bit)) {
                        seen_mask |= bit;
                        distinct++;
                    }
                }
            } else {
                score -= 3;
            }
        }
        /* Favor top-row necessity and compact branching */
        if (!pat_is_wild(m->rows[0].pats[c])) score += 100;
        score -= (int32_t)(distinct * 2u);
        if (score > best_score) {
            best_score = score;
            best_col = c;
        }
    }
    return best_col;
}

static Occurrence extend_occ(Occurrence parent, uint8_t field_idx) {
    Occurrence out = parent;
    if (out.depth < 6u) {
        out.path[out.depth++] = field_idx;
    }
    return out;
}

/* Specialize matrix P on constructor (tag, arity) at column `col` */
static PatMatrix specialize_matrix(const PatMatrix *m, uint32_t col, int32_t tag, uint32_t arity) {
    PatMatrix out = {0};
    uint32_t new_ncols = m->ncols - 1u + arity;
    out.ncols = new_ncols;
    out.rows = (PatRow *)glorp_calloc(m->nrows, sizeof(PatRow));

    for (uint32_t r = 0; r < m->nrows; r++) {
        Pat *p = m->rows[r].pats[col];
        int match = 0;
        int is_wild = pat_is_wild(p);
        if (is_wild) match = 1;
        else if (p->kind == PAT_CTOR && p->value == tag) match = 1;

        if (!match) continue;

        PatRow *dst = &out.rows[out.nrows++];
        dst->action_id = m->rows[r].action_id;
        dst->orig_arm = m->rows[r].orig_arm;
        dst->pats = (Pat **)glorp_calloc(new_ncols ? new_ncols : 1u, sizeof(Pat *));
        dst->occs = (Occurrence *)glorp_calloc(new_ncols ? new_ncols : 1u, sizeof(Occurrence));

        uint32_t k = 0u;
        for (uint32_t c = 0; c < m->ncols; c++) {
            if (c == col) {
                for (uint32_t a = 0; a < arity; a++) {
                    dst->pats[k] = (is_wild || !p->subs[a]) ? mk_wild() : p->subs[a];
                    dst->occs[k] = extend_occ(m->rows[r].occs[col], (uint8_t)a);
                    k++;
                }
            } else {
                dst->pats[k] = m->rows[r].pats[c];
                dst->occs[k] = m->rows[r].occs[c];
                k++;
            }
        }
    }
    return out;
}

/* Default matrix D(P) retaining wildcard rows at `col` */
static PatMatrix default_matrix(const PatMatrix *m, uint32_t col) {
    PatMatrix out = {0};
    uint32_t new_ncols = m->ncols - 1u;
    out.ncols = new_ncols;
    out.rows = (PatRow *)glorp_calloc(m->nrows, sizeof(PatRow));

    for (uint32_t r = 0; r < m->nrows; r++) {
        Pat *p = m->rows[r].pats[col];
        if (!pat_is_wild(p)) continue;

        PatRow *dst = &out.rows[out.nrows++];
        dst->action_id = m->rows[r].action_id;
        dst->orig_arm = m->rows[r].orig_arm;
        dst->pats = (Pat **)glorp_calloc(new_ncols ? new_ncols : 1u, sizeof(Pat *));
        dst->occs = (Occurrence *)glorp_calloc(new_ncols ? new_ncols : 1u, sizeof(Occurrence));

        uint32_t k = 0u;
        for (uint32_t c = 0; c < m->ncols; c++) {
            if (c == col) continue;
            dst->pats[k] = m->rows[r].pats[c];
            dst->occs[k] = m->rows[r].occs[c];
            k++;
        }
    }
    return out;
}

static DTNode *compile_matrix(const PatMatrix *m, uint8_t *reachable_arms, uint32_t *node_count) {
    DTNode *n = (DTNode *)glorp_calloc(1u, sizeof(DTNode));
    (*node_count)++;

    if (m->nrows == 0u) {
        n->kind = DT_FAIL;
        return n;
    }

    int all_wild = 1;
    for (uint32_t c = 0; c < m->ncols; c++) {
        if (!pat_is_wild(m->rows[0].pats[c])) {
            all_wild = 0;
            break;
        }
    }
    if (all_wild) {
        n->kind = DT_LEAF;
        n->action_id = m->rows[0].action_id;
        reachable_arms[m->rows[0].orig_arm] = 1u;
        return n;
    }

    uint32_t col = select_best_column(m);
    Occurrence occ = m->rows[0].occs[col];

    /* Collect distinct constructor tags in column `col` */
    uint32_t tags[16];
    uint32_t ntags = 0u;
    for (uint32_t r = 0; r < m->nrows; r++) {
        Pat *p = m->rows[r].pats[col];
        if (!pat_is_wild(p) && p->kind == PAT_CTOR) {
            uint32_t tag = (uint32_t)p->value;
            int found = 0;
            for (uint32_t k = 0; k < ntags; k++) {
                if (tags[k] == tag) { found = 1; break; }
            }
            if (!found && ntags < 16u) tags[ntags++] = tag;
        }
    }

    PatMatrix def = default_matrix(m, col);
    DTNode *def_tree = compile_matrix(&def, reachable_arms, node_count);

    if (ntags == 1u) {
        uint32_t tag = tags[0];
        uint32_t ar = ctor_arity((CtorTag)tag);
        PatMatrix spec = specialize_matrix(m, col, (int32_t)tag, ar);
        n->kind = DT_CAST_TEST;
        n->occ = occ;
        n->ctor_tag = tag;
        n->arity = (uint8_t)ar;
        n->ncases = 1u;
        n->case_trees = (DTNode **)glorp_calloc(1u, sizeof(DTNode *));
        n->case_trees[0] = compile_matrix(&spec, reachable_arms, node_count);
        n->default_tree = def_tree;
        return n;
    }

    n->kind = DT_SWITCH;
    n->occ = occ;
    n->ncases = ntags;
    n->case_tags = (uint32_t *)glorp_calloc(ntags, sizeof(uint32_t));
    n->case_trees = (DTNode **)glorp_calloc(ntags, sizeof(DTNode *));
    for (uint32_t k = 0; k < ntags; k++) {
        uint32_t tag = tags[k];
        uint32_t ar = ctor_arity((CtorTag)tag);
        PatMatrix spec = specialize_matrix(m, col, (int32_t)tag, ar);
        n->case_tags[k] = tag;
        n->case_trees[k] = compile_matrix(&spec, reachable_arms, node_count);
    }
    n->default_tree = def_tree;
    return n;
}

typedef struct {
    FlatDTNode *nodes;
    uint32_t len;
    uint32_t cap;
    uint32_t *cases; /* pairs of (tag, target_idx) */
    uint32_t cases_len;
} FlatBuilder;

static uint32_t flatten_dt(FlatBuilder *fb, DTNode *node) {
    uint32_t idx = fb->len++;
    FlatDTNode *f = &fb->nodes[idx];
    f->kind = (uint32_t)node->kind;
    f->path_len = node->occ.depth;
    f->path_lo = (uint32_t)node->occ.path[0] |
                 ((uint32_t)node->occ.path[1] << 8) |
                 ((uint32_t)node->occ.path[2] << 16) |
                 ((uint32_t)node->occ.path[3] << 24);
    f->path_hi_arity = (uint32_t)node->occ.path[4] |
                       ((uint32_t)node->occ.path[5] << 8) |
                       ((uint32_t)node->arity << 16);
    f->lit_match = -1;

    if (node->kind == DT_FAIL) {
        f->tag_or_action = 0u;
    } else if (node->kind == DT_LEAF) {
        f->tag_or_action = node->action_id;
    } else if (node->kind == DT_CAST_TEST) {
        f->tag_or_action = node->ctor_tag;
        f->then_or_cases = flatten_dt(fb, node->case_trees[0]);
        f->else_idx = flatten_dt(fb, node->default_tree);
    } else {
        f->tag_or_action = node->ncases;
        uint32_t start = fb->cases_len;
        fb->cases_len += node->ncases;
        f->then_or_cases = start;
        for (uint32_t k = 0; k < node->ncases; k++) {
            uint32_t target = flatten_dt(fb, node->case_trees[k]);
            fb->cases[(start + k) * 2u] = node->case_tags[k];
            fb->cases[(start + k) * 2u + 1u] = target;
        }
        f->else_idx = flatten_dt(fb, node->default_tree);
    }
    return idx;
}

uint32_t compile_and_eval_adt_trees(void) {
    /* Algebraic simplifier pattern matrix (12 nested rules) */
    enum { N_ARMS = 12 };
    Pat *arm_pats[N_ARMS];
    uint32_t arm_actions[N_ARMS] = { 101u, 102u, 103u, 104u, 105u, 106u, 107u, 108u, 109u, 110u, 111u, 112u };

    arm_pats[0]  = mk_ctor2(CTOR_ADD, mk_ctor0(CTOR_LIT), mk_ctor1(CTOR_NEG, mk_wild()));
    arm_pats[1]  = mk_ctor2(CTOR_ADD, mk_ctor1(CTOR_NEG, mk_wild()), mk_ctor0(CTOR_LIT));
    arm_pats[2]  = mk_ctor2(CTOR_ADD, mk_ctor2(CTOR_MUL, mk_wild(), mk_wild()), mk_ctor0(CTOR_VAR));
    arm_pats[3]  = mk_ctor2(CTOR_MUL, mk_ctor0(CTOR_LIT), mk_ctor2(CTOR_ADD, mk_wild(), mk_wild()));
    arm_pats[4]  = mk_ctor2(CTOR_MUL, mk_ctor1(CTOR_NEG, mk_ctor1(CTOR_NEG, mk_wild())), mk_wild());
    arm_pats[5]  = mk_ctor1(CTOR_NEG, mk_ctor1(CTOR_NEG, mk_wild()));
    arm_pats[6]  = mk_ctor1(CTOR_NEG, mk_ctor2(CTOR_ADD, mk_wild(), mk_wild()));
    arm_pats[7]  = mk_ctor2(CTOR_LET, mk_ctor0(CTOR_LIT), mk_ctor2(CTOR_ADD, mk_ctor0(CTOR_VAR), mk_wild()));
    arm_pats[8]  = mk_ctor2(CTOR_CONS, mk_ctor0(CTOR_LIT), mk_ctor2(CTOR_CONS, mk_wild(), mk_ctor0(CTOR_NIL)));
    arm_pats[9]  = mk_ctor2(CTOR_CONS, mk_wild(), mk_ctor0(CTOR_NIL));
    arm_pats[10] = mk_ctor2(CTOR_ADD, mk_wild(), mk_wild());
    arm_pats[11] = mk_wild();

    PatMatrix mat = {0};
    mat.ncols = 1u;
    mat.nrows = N_ARMS;
    mat.rows = (PatRow *)glorp_calloc(N_ARMS, sizeof(PatRow));
    for (uint32_t i = 0; i < N_ARMS; i++) {
        mat.rows[i].pats = (Pat **)glorp_calloc(1u, sizeof(Pat *));
        mat.rows[i].pats[0] = arm_pats[i];
        mat.rows[i].occs = (Occurrence *)glorp_calloc(1u, sizeof(Occurrence));
        mat.rows[i].action_id = arm_actions[i];
        mat.rows[i].orig_arm = i;
    }

    uint8_t reachable[N_ARMS] = {0};
    uint32_t dt_nodes = 0u;
    DTNode *root_dt = compile_matrix(&mat, reachable, &dt_nodes);

    FlatBuilder fb = {0};
    fb.cap = dt_nodes + 4u;
    fb.nodes = (FlatDTNode *)glorp_calloc(fb.cap, sizeof(FlatDTNode));
    fb.cases = (uint32_t *)glorp_calloc(dt_nodes * 8u, sizeof(uint32_t));
    flatten_dt(&fb, root_dt);

    /* Synthesize 32 diverse nested ADT expressions */
    FlatExprNode *exprs = (FlatExprNode *)glorp_calloc(256u, sizeof(FlatExprNode));
    uint32_t *roots = (uint32_t *)glorp_calloc(32u, sizeof(uint32_t));
    uint32_t n_nodes = 0u;
    uint64_t rng = 0x517cc1b727220a95ULL;

    for (uint32_t t = 0; t < 32u; t++) {
        uint32_t l0 = n_nodes++;
        exprs[l0] = (FlatExprNode){ CTOR_LIT, (int32_t)(t * 3u + 1u), -1, -1 };
        uint32_t v0 = n_nodes++;
        exprs[v0] = (FlatExprNode){ CTOR_VAR, (int32_t)(t & 7u), -1, -1 };
        uint32_t nil0 = n_nodes++;
        exprs[nil0] = (FlatExprNode){ CTOR_NIL, 0, -1, -1 };

        uint64_t r = glorp_splitmix64(&rng) % 7u;
        if (r == 0u) {
            uint32_t neg = n_nodes++;
            exprs[neg] = (FlatExprNode){ CTOR_NEG, 0, (int32_t)v0, -1 };
            uint32_t add = n_nodes++;
            exprs[add] = (FlatExprNode){ CTOR_ADD, 0, (int32_t)l0, (int32_t)neg };
            roots[t] = add;
        } else if (r == 1u) {
            uint32_t mul = n_nodes++;
            exprs[mul] = (FlatExprNode){ CTOR_MUL, 0, (int32_t)l0, (int32_t)v0 };
            uint32_t add = n_nodes++;
            exprs[add] = (FlatExprNode){ CTOR_ADD, 0, (int32_t)mul, (int32_t)v0 };
            roots[t] = add;
        } else if (r == 2u) {
            uint32_t n1 = n_nodes++;
            exprs[n1] = (FlatExprNode){ CTOR_NEG, 0, (int32_t)l0, -1 };
            uint32_t n2 = n_nodes++;
            exprs[n2] = (FlatExprNode){ CTOR_NEG, 0, (int32_t)n1, -1 };
            uint32_t mul = n_nodes++;
            exprs[mul] = (FlatExprNode){ CTOR_MUL, 0, (int32_t)n2, (int32_t)v0 };
            roots[t] = mul;
        } else if (r == 3u) {
            uint32_t add = n_nodes++;
            exprs[add] = (FlatExprNode){ CTOR_ADD, 0, (int32_t)v0, (int32_t)l0 };
            uint32_t letn = n_nodes++;
            exprs[letn] = (FlatExprNode){ CTOR_LET, (int32_t)t, (int32_t)l0, (int32_t)add };
            roots[t] = letn;
        } else if (r == 4u) {
            uint32_t c1 = n_nodes++;
            exprs[c1] = (FlatExprNode){ CTOR_CONS, 0, (int32_t)v0, (int32_t)nil0 };
            uint32_t c2 = n_nodes++;
            exprs[c2] = (FlatExprNode){ CTOR_CONS, 0, (int32_t)l0, (int32_t)c1 };
            roots[t] = c2;
        } else if (r == 5u) {
            uint32_t add = n_nodes++;
            exprs[add] = (FlatExprNode){ CTOR_ADD, 0, (int32_t)l0, (int32_t)v0 };
            uint32_t neg = n_nodes++;
            exprs[neg] = (FlatExprNode){ CTOR_NEG, 0, (int32_t)add, -1 };
            roots[t] = neg;
        } else {
            uint32_t add = n_nodes++;
            exprs[add] = (FlatExprNode){ CTOR_ADD, 0, (int32_t)v0, (int32_t)l0 };
            roots[t] = add;
        }
    }

    uint64_t gc_res = gc_eval_dt_suite(
        (uint32_t)(uintptr_t)fb.nodes, fb.len,
        (uint32_t)(uintptr_t)fb.cases,
        (uint32_t)(uintptr_t)exprs,
        (uint32_t)(uintptr_t)roots,
        32u
    );

    uint32_t reach_mask = 0u;
    for (uint32_t i = 0; i < N_ARMS; i++) {
        if (reachable[i]) reach_mask |= (1u << i);
    }

    uint32_t tree_hash = XXH32(fb.nodes, fb.len * sizeof(FlatDTNode), 0x44544743u);
    uint32_t gc_hash = (uint32_t)(gc_res & 0xffffffffu);
    uint32_t gc_checks = (uint32_t)(gc_res >> 32);
    return tree_hash ^ gc_hash ^ (gc_checks * 2654435761u) ^ (reach_mask << 16) ^ dt_nodes;
}
