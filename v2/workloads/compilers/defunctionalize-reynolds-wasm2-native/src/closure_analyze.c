#include "ast.h"

typedef struct {
    int32_t syms[64];
    int32_t count;
} SymSet;

static bool symset_has(const SymSet *s, int32_t sym) {
    for (int32_t i = 0; i < s->count; i++) {
        if (s->syms[i] == sym) return true;
    }
    return false;
}

static void symset_add(SymSet *s, int32_t sym) {
    if (!symset_has(s, sym) && s->count < 64) {
        s->syms[s->count++] = sym;
    }
}

static void collect_free_vars(HoExpr *e, const SymSet *bound, SymSet *free_out) {
    if (!e) return;
    switch (e->kind) {
        case HO_INT:
        case HO_BOOL:
            break;
        case HO_VAR:
            if (!symset_has(bound, e->sym)) {
                symset_add(free_out, e->sym);
            }
            break;
        case HO_LAM: {
            SymSet nb = *bound;
            symset_add(&nb, e->sym);
            collect_free_vars(e->a, &nb, free_out);
            break;
        }
        case HO_LET: {
            collect_free_vars(e->a, bound, free_out);
            SymSet nb = *bound;
            symset_add(&nb, e->sym);
            collect_free_vars(e->b, &nb, free_out);
            break;
        }
        case HO_LETREC: {
            SymSet nb = *bound;
            symset_add(&nb, e->sym);
            collect_free_vars(e->a, &nb, free_out);
            collect_free_vars(e->b, &nb, free_out);
            break;
        }
        case HO_APP:
        case HO_BINOP:
        case HO_PAIR:
            collect_free_vars(e->a, bound, free_out);
            collect_free_vars(e->b, bound, free_out);
            break;
        case HO_IF:
            collect_free_vars(e->a, bound, free_out);
            collect_free_vars(e->b, bound, free_out);
            collect_free_vars(e->c, bound, free_out);
            break;
        case HO_FST:
        case HO_SND:
            collect_free_vars(e->a, bound, free_out);
            break;
    }
}

static void register_dispatcher_tag(CtorRegistry *reg, int32_t sig_class, int32_t tag_id) {
    for (int32_t i = 0; i < reg->n_dispatchers; i++) {
        if (reg->dispatchers[i].sig_class == sig_class) {
            ApplyDispatcher *d = &reg->dispatchers[i];
            if (d->n_ctors < MAX_CTORS) {
                d->ctor_tags[d->n_ctors++] = tag_id;
            }
            return;
        }
    }
    if (reg->n_dispatchers < MAX_SIG_CLASSES) {
        ApplyDispatcher *d = &reg->dispatchers[reg->n_dispatchers++];
        d->sig_class = sig_class;
        d->n_ctors = 1;
        d->ctor_tags[0] = tag_id;
    }
}

static void scan_lambdas(HoExpr *e, const SymSet *letrec_globals, CtorRegistry *reg) {
    if (!e) return;
    switch (e->kind) {
        case HO_INT:
        case HO_BOOL:
        case HO_VAR:
            break;
        case HO_LAM: {
            if (reg->n_ctors < MAX_CTORS) {
                int32_t tag_id = reg->n_ctors;
                ClosureCtor *c = &reg->ctors[reg->n_ctors++];
                c->tag_id = tag_id;
                c->sig_class = e->sig_hint;
                c->param_sym = e->sym;
                c->ho_lam = e;
                c->fo_body = NULL;

                /* Free variables of lambda body excluding param and globally recursive letrec symbols */
                SymSet bound = *letrec_globals;
                symset_add(&bound, e->sym);
                SymSet fv = { .count = 0 };
                collect_free_vars(e->a, &bound, &fv);

                c->n_free = fv.count < MAX_FREE_VARS ? fv.count : MAX_FREE_VARS;
                for (int32_t i = 0; i < c->n_free; i++) {
                    c->free_syms[i] = fv.syms[i];
                }
                register_dispatcher_tag(reg, c->sig_class, tag_id);
            }
            scan_lambdas(e->a, letrec_globals, reg);
            break;
        }
        case HO_LETREC: {
            /* Keep letrec-bound self-referential functions visible unless captured inside inner closure */
            SymSet nlr = *letrec_globals;
            symset_add(&nlr, e->sym);
            scan_lambdas(e->a, &nlr, reg);
            scan_lambdas(e->b, &nlr, reg);
            break;
        }
        case HO_LET:
        case HO_APP:
        case HO_BINOP:
        case HO_PAIR:
            scan_lambdas(e->a, letrec_globals, reg);
            scan_lambdas(e->b, letrec_globals, reg);
            break;
        case HO_IF:
            scan_lambdas(e->a, letrec_globals, reg);
            scan_lambdas(e->b, letrec_globals, reg);
            scan_lambdas(e->c, letrec_globals, reg);
            break;
        case HO_FST:
        case HO_SND:
            scan_lambdas(e->a, letrec_globals, reg);
            break;
    }
}

void analyze_closures(HoExpr *root, CtorRegistry *reg) {
    reg->n_ctors = 0;
    reg->n_dispatchers = 0;
    reg->next_fo_id = 1;
    SymSet letrec_globals = { .count = 0 };
    scan_lambdas(root, &letrec_globals, reg);
}
