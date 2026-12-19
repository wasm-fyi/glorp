#include "magic_sets.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void *ms_calloc(size_t n, size_t sz) {
    size_t tot = n * sz;
    void *p = glorp_malloc(tot);
    if (p) __builtin_memset(p, 0, tot);
    return p;
}

/* Predicate IDs:
 *   0: flat(X, Y)   [EDB]
 *   1: up(X, Y)     [EDB]
 *   2: down(X, Y)   [EDB]
 *   3: edge(X, Y)   [EDB]
 *   4: alloc(X, H)  [EDB]
 *   5: assign(P, Q) [EDB]
 *   6: sg(X, Y)     [IDB]
 *   7: reach(X, Y)  [IDB]
 *   8: pts(P, H)    [IDB]
 *   16..31: magic predicates (16 + idb_pred_id)
 */
enum {
    P_FLAT = 0, P_UP = 1, P_DOWN = 2, P_EDGE = 3, P_ALLOC = 4, P_ASSIGN = 5,
    P_SG = 6, P_REACH = 7, P_PTS = 8
};

static int is_idb(uint32_t pred_id) {
    return pred_id >= P_SG && pred_id <= P_PTS;
}

static uint32_t magic_pred_of(uint32_t pred_id, uint8_t adorn) {
    return 16u + ((pred_id - P_SG) * 4u) + (adorn & 3u);
}

static DTerm mk_var(uint32_t v) { return (DTerm){ TERM_VAR, v }; }
static DTerm mk_con(uint32_t c) { return (DTerm){ TERM_CONST, c }; }

static DAtom mk_atom2(uint32_t p, DTerm a, DTerm b) {
    DAtom at = {0};
    at.pred_id = p;
    at.arity = 2u;
    at.args[0] = a;
    at.args[1] = b;
    return at;
}

typedef struct {
    DRule rules[MAX_RULES];
    uint32_t n_rules;
    AdornEdge edges[128];
    uint32_t n_edges;
    uint32_t seen_adorn[16]; /* bitmask of seen adornments per predicate */
} MagicCompiler;

static void add_adorn_work(MagicCompiler *mc, uint32_t p, uint8_t adorn,
                           uint32_t *wq_p, uint8_t *wq_a, uint32_t *wq_tail) {
    if (!is_idb(p)) return;
    if (mc->seen_adorn[p] & (1u << (adorn & 15u))) return;
    mc->seen_adorn[p] |= (1u << (adorn & 15u));
    wq_p[*wq_tail] = p;
    wq_a[*wq_tail] = adorn;
    (*wq_tail)++;
}

static DAtom make_magic_atom(const DAtom *src, uint8_t adorn) {
    DAtom m = {0};
    m.pred_id = magic_pred_of(src->pred_id, adorn);
    m.is_magic = 1u;
    uint8_t k = 0u;
    for (uint8_t i = 0; i < src->arity; i++) {
        if (adorn & (1u << i)) {
            m.args[k++] = src->args[i];
        }
    }
    m.arity = k;
    return m;
}

/* Sideways Information Passing (SIP) adornment & Magic-Sets rewriting */
static void magic_rewrite(const DRule *orig_rules, uint32_t n_orig,
                          uint32_t query_pred, uint8_t query_adorn,
                          MagicCompiler *mc) {
    uint32_t wq_p[64];
    uint8_t wq_a[64];
    uint32_t wq_head = 0u, wq_tail = 0u;

    add_adorn_work(mc, query_pred, query_adorn, wq_p, wq_a, &wq_tail);

    while (wq_head < wq_tail) {
        uint32_t cur_p = wq_p[wq_head];
        uint8_t cur_a = wq_a[wq_head];
        wq_head++;

        for (uint32_t r = 0; r < n_orig; r++) {
            const DRule *rule = &orig_rules[r];
            if (rule->head.pred_id != cur_p) continue;

            uint32_t bound_vars = 0u;
            for (uint8_t i = 0; i < rule->head.arity; i++) {
                if ((cur_a & (1u << i)) && rule->head.args[i].kind == TERM_VAR) {
                    bound_vars |= (1u << (rule->head.args[i].val & 31u));
                }
            }

            DAtom magic_guard = make_magic_atom(&rule->head, cur_a);

            /* Emit guarded adorned rule: H^a :- magic_H^a, B1^a1, ..., Bn^an */
            DRule *out_r = &mc->rules[mc->n_rules++];
            out_r->head = rule->head;
            out_r->head.adorn_mask = cur_a;
            out_r->n_body = 0u;
            if (magic_guard.arity > 0u) {
                out_r->body[out_r->n_body++] = magic_guard;
            }

            /* Propagate bound variables left-to-right across subgoals (SIP) */
            for (uint32_t b = 0; b < rule->n_body; b++) {
                DAtom sub = rule->body[b];
                uint8_t sub_adorn = 0u;
                for (uint8_t i = 0; i < sub.arity; i++) {
                    if (sub.args[i].kind == TERM_CONST ||
                        (bound_vars & (1u << (sub.args[i].val & 31u)))) {
                        sub_adorn |= (1u << i);
                    }
                }
                sub.adorn_mask = sub_adorn;
                out_r->body[out_r->n_body++] = sub;

                if (is_idb(sub.pred_id)) {
                    if (mc->n_edges < 128u) {
                        mc->edges[mc->n_edges++] = (AdornEdge){
                            cur_p, cur_a, sub.pred_id, sub_adorn, (uint16_t)r
                        };
                    }
                    add_adorn_work(mc, sub.pred_id, sub_adorn, wq_p, wq_a, &wq_tail);

                    /* Emit supplementary Magic rule for IDB subgoal */
                    DAtom sub_magic = make_magic_atom(&sub, sub_adorn);
                    if (sub_magic.arity > 0u && mc->n_rules < MAX_RULES) {
                        DRule *mr = &mc->rules[mc->n_rules++];
                        mr->head = sub_magic;
                        mr->n_body = 0u;
                        if (magic_guard.arity > 0u) {
                            mr->body[mr->n_body++] = magic_guard;
                        }
                        for (uint32_t prev = 0; prev < b; prev++) {
                            mr->body[mr->n_body++] = out_r->body[1u + prev];
                        }
                    }
                }

                /* Subgoal binds all its variables after evaluation */
                for (uint8_t i = 0; i < sub.arity; i++) {
                    if (sub.args[i].kind == TERM_VAR) {
                        bound_vars |= (1u << (sub.args[i].val & 31u));
                    }
                }
            }
        }
    }
}

/* Relation storage with 64-bit pointer arithmetic & open-addressed key index */
typedef struct {
    uint32_t *a;
    uint32_t *b;
    uint32_t count;
    uint32_t cap;
    uint32_t *probe_keys;
    uint32_t probe_mask;
} Rel2;

static Rel2 *rel_new(uint32_t cap) {
    Rel2 *r = (Rel2 *)ms_calloc(1u, sizeof(Rel2));
    r->cap = cap;
    r->a = (uint32_t *)ms_calloc(cap, sizeof(uint32_t));
    r->b = (uint32_t *)ms_calloc(cap, sizeof(uint32_t));
    r->probe_mask = 1023u;
    r->probe_keys = (uint32_t *)ms_calloc(1024u, sizeof(uint32_t));
    return r;
}

static void rel_insert(Rel2 *r, uint32_t x, uint32_t y) {
    for (uint32_t i = 0; i < r->count; i++) {
        if (r->a[i] == x && r->b[i] == y) return;
    }
    if (r->count >= r->cap) return;
    uint32_t idx = r->count++;
    r->a[idx] = x;
    r->b[idx] = y;
    uint32_t key = (x * 131u) ^ (y + 1u);
    if (key == 0u) key = 1u;
    uint32_t slot = (key * 0x9e3779b1u) & r->probe_mask;
    while (r->probe_keys[slot] != 0u && r->probe_keys[slot] != key) {
        slot = (slot + 1u) & r->probe_mask;
    }
    r->probe_keys[slot] = key;
}

typedef struct {
    uint32_t vals[256];
    uint32_t count;
} Set1;

static int set1_add(Set1 *s, uint32_t v) {
    for (uint32_t i = 0; i < s->count; i++) {
        if (s->vals[i] == v) return 0;
    }
    if (s->count < 256u) {
        s->vals[s->count++] = v;
        return 1;
    }
    return 0;
}

static int rel2_add(Rel2 *r, uint32_t x, uint32_t y) {
    for (uint32_t i = 0; i < r->count; i++) {
        if (r->a[i] == x && r->b[i] == y) return 0;
    }
    rel_insert(r, x, y);
    return 1;
}

uint64_t run_datalog_magic_sets(void) {
    /* 1. Build stratified Datalog rules */
    DRule orig[8];
    uint32_t n_orig = 0u;

    /* sg(X, Y) :- flat(X, Y) */
    orig[n_orig].head = mk_atom2(P_SG, mk_var(0), mk_var(1));
    orig[n_orig].n_body = 1u;
    orig[n_orig].body[0] = mk_atom2(P_FLAT, mk_var(0), mk_var(1));
    n_orig++;

    /* sg(X, Y) :- up(X, X1), sg(X1, Y1), down(Y1, Y) */
    orig[n_orig].head = mk_atom2(P_SG, mk_var(0), mk_var(1));
    orig[n_orig].n_body = 3u;
    orig[n_orig].body[0] = mk_atom2(P_UP, mk_var(0), mk_var(2));
    orig[n_orig].body[1] = mk_atom2(P_SG, mk_var(2), mk_var(3));
    orig[n_orig].body[2] = mk_atom2(P_DOWN, mk_var(3), mk_var(1));
    n_orig++;

    /* reach(X, Y) :- edge(X, Y) */
    orig[n_orig].head = mk_atom2(P_REACH, mk_var(0), mk_var(1));
    orig[n_orig].n_body = 1u;
    orig[n_orig].body[0] = mk_atom2(P_EDGE, mk_var(0), mk_var(1));
    n_orig++;

    /* reach(X, Z) :- reach(X, Y), edge(Y, Z) */
    orig[n_orig].head = mk_atom2(P_REACH, mk_var(0), mk_var(2));
    orig[n_orig].n_body = 2u;
    orig[n_orig].body[0] = mk_atom2(P_REACH, mk_var(0), mk_var(1));
    orig[n_orig].body[1] = mk_atom2(P_EDGE, mk_var(1), mk_var(2));
    n_orig++;

    /* pts(P, H) :- alloc(P, H) */
    orig[n_orig].head = mk_atom2(P_PTS, mk_var(0), mk_var(1));
    orig[n_orig].n_body = 1u;
    orig[n_orig].body[0] = mk_atom2(P_ALLOC, mk_var(0), mk_var(1));
    n_orig++;

    /* pts(P, H) :- assign(P, Q), pts(Q, H) */
    orig[n_orig].head = mk_atom2(P_PTS, mk_var(0), mk_var(2));
    orig[n_orig].n_body = 2u;
    orig[n_orig].body[0] = mk_atom2(P_ASSIGN, mk_var(0), mk_var(1));
    orig[n_orig].body[1] = mk_atom2(P_PTS, mk_var(1), mk_var(2));
    n_orig++;

    /* reach(X, Y) :- flat(X, 14), edge(X, Y) (constant-bound SIP rule) */
    orig[n_orig].head = mk_atom2(P_REACH, mk_var(0), mk_var(1));
    orig[n_orig].n_body = 2u;
    orig[n_orig].body[0] = mk_atom2(P_FLAT, mk_var(0), mk_con(14u));
    orig[n_orig].body[1] = mk_atom2(P_EDGE, mk_var(0), mk_var(1));
    n_orig++;

    /* 2. Run Magic-Sets Adornment + Rewriting for bound queries sg(b, f), reach(b, f), pts(b, f) */
    MagicCompiler *mc = (MagicCompiler *)ms_calloc(1u, sizeof(MagicCompiler));
    magic_rewrite(orig, n_orig, P_SG, 0x1u, mc);
    magic_rewrite(orig, n_orig, P_REACH, 0x1u, mc);
    magic_rewrite(orig, n_orig, P_PTS, 0x1u, mc);

    /* 3. Populate EDB graph relations (multiple disconnected components so Magic-Sets prunes heavily) */
    Rel2 *r_up = rel_new(512u);
    Rel2 *r_flat = rel_new(512u);
    Rel2 *r_down = rel_new(512u);
    Rel2 *r_edge = rel_new(512u);
    Rel2 *r_alloc = rel_new(512u);
    Rel2 *r_assign = rel_new(512u);

    for (uint32_t comp = 0; comp < 8u; comp++) {
        uint32_t base = comp * 16u + 1u;
        for (uint32_t i = 0; i < 6u; i++) {
            rel_insert(r_up, base + i, base + i + 1u);
            rel_insert(r_down, base + 8u + i + 1u, base + 8u + i);
            rel_insert(r_edge, base + i, base + i + 1u);
            rel_insert(r_assign, base + i, base + i + 1u);
        }
        rel_insert(r_flat, base + 6u, base + 14u);
        rel_insert(r_flat, base + 3u, base + 11u);
        rel_insert(r_alloc, base + 5u, 1000u + comp);
        rel_insert(r_alloc, base + 6u, 2000u + comp);
        rel_insert(r_edge, base + 6u, base + 2u);
    }

    /* Snapshot EDB table via bulk-memory memcpy */
    Rel2 *r_edge_copy = rel_new(512u);
    __builtin_memcpy(r_edge_copy->a, r_edge->a, r_edge->count * sizeof(uint32_t));
    __builtin_memcpy(r_edge_copy->b, r_edge->b, r_edge->count * sizeof(uint32_t));
    r_edge_copy->count = r_edge->count;

    /* 4. Semi-naive evaluation of Magic-Sets rewritten sg_bf(query_node=1, ?Y) */
    Set1 *magic_sg = (Set1 *)ms_calloc(1u, sizeof(Set1));
    Set1 *magic_reach = (Set1 *)ms_calloc(1u, sizeof(Set1));
    Set1 *magic_pts = (Set1 *)ms_calloc(1u, sizeof(Set1));
    Rel2 *sg_bf = rel_new(512u);
    Rel2 *reach_bf = rel_new(512u);
    Rel2 *pts_bf = rel_new(512u);

    set1_add(magic_sg, 1u);
    set1_add(magic_reach, 1u);
    set1_add(magic_pts, 1u);

    uint32_t probe_hits = 0u;
    for (uint32_t iter = 0; iter < 32u; iter++) {
        int changed = 0;

        /* Magic rule: magic_sg_bf(X1) :- magic_sg_bf(X), up(X, X1) */
        for (uint32_t m = 0; m < magic_sg->count; m++) {
            uint32_t x = magic_sg->vals[m];
            for (uint32_t i = 0; i < r_up->count; i++) {
                if (r_up->a[i] == x) changed |= set1_add(magic_sg, r_up->b[i]);
            }
            for (uint32_t i = 0; i < r_flat->count; i++) {
                if (r_flat->a[i] == x) changed |= rel2_add(sg_bf, x, r_flat->b[i]);
            }
        }
        /* Guarded recursive rule: sg_bf(X, Y) :- magic_sg_bf(X), up(X, X1), sg_bf(X1, Y1), down(Y1, Y) */
        for (uint32_t m = 0; m < magic_sg->count; m++) {
            uint32_t x = magic_sg->vals[m];
            for (uint32_t i = 0; i < r_up->count; i++) {
                if (r_up->a[i] != x) continue;
                uint32_t x1 = r_up->b[i];
                for (uint32_t j = 0; j < sg_bf->count; j++) {
                    if (sg_bf->a[j] != x1) continue;
                    uint32_t y1 = sg_bf->b[j];
                    for (uint32_t k = 0; k < r_down->count; k++) {
                        if (r_down->a[k] == y1) changed |= rel2_add(sg_bf, x, r_down->b[k]);
                    }
                }
            }
        }

        /* Magic reach_bf(X, ?Y) */
        for (uint32_t m = 0; m < magic_reach->count; m++) {
            uint32_t x = magic_reach->vals[m];
            for (uint32_t i = 0; i < r_edge_copy->count; i++) {
                if (r_edge_copy->a[i] == x) {
                    changed |= rel2_add(reach_bf, x, r_edge_copy->b[i]);
                    probe_hits += bh64_hint_join_probe(
                        (uint64_t)(uintptr_t)r_edge->probe_keys,
                        (x * 131u) ^ (r_edge_copy->b[i] + 1u),
                        r_edge->probe_mask
                    );
                }
            }
        }
        for (uint32_t j = 0; j < reach_bf->count; j++) {
            uint32_t x = reach_bf->a[j];
            uint32_t y = reach_bf->b[j];
            for (uint32_t k = 0; k < r_edge_copy->count; k++) {
                if (r_edge_copy->a[k] == y) changed |= rel2_add(reach_bf, x, r_edge_copy->b[k]);
            }
        }

        /* Magic pts_bf(P, ?H) */
        for (uint32_t m = 0; m < magic_pts->count; m++) {
            uint32_t p = magic_pts->vals[m];
            for (uint32_t i = 0; i < r_assign->count; i++) {
                if (r_assign->a[i] == p) changed |= set1_add(magic_pts, r_assign->b[i]);
            }
            for (uint32_t i = 0; i < r_alloc->count; i++) {
                if (r_alloc->a[i] == p) changed |= rel2_add(pts_bf, p, r_alloc->b[i]);
            }
        }
        for (uint32_t m = 0; m < magic_pts->count; m++) {
            uint32_t p = magic_pts->vals[m];
            for (uint32_t i = 0; i < r_assign->count; i++) {
                if (r_assign->a[i] != p) continue;
                uint32_t q = r_assign->b[i];
                for (uint32_t j = 0; j < pts_bf->count; j++) {
                    if (pts_bf->a[j] == q) changed |= rel2_add(pts_bf, p, pts_bf->b[j]);
                }
            }
        }

        if (!changed) break;
    }

    uint64_t h = XXH64(mc->rules, mc->n_rules * sizeof(DRule), 0x4D414749433634ULL);
    h = XXH64(mc->edges, mc->n_edges * sizeof(AdornEdge), h);
    h = XXH64(sg_bf->a, sg_bf->count * sizeof(uint32_t), h);
    h = XXH64(sg_bf->b, sg_bf->count * sizeof(uint32_t), h);
    h = XXH64(reach_bf->b, reach_bf->count * sizeof(uint32_t), h);
    h = XXH64(pts_bf->b, pts_bf->count * sizeof(uint32_t), h);
    h ^= ((uint64_t)probe_hits * 0x9e3779b97f4a7c15ULL);
    h ^= ((uint64_t)sg_bf->count << 40) ^ ((uint64_t)reach_bf->count << 20) ^ pts_bf->count;
    return h;
}
