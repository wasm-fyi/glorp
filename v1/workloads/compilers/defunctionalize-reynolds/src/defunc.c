#include "ast.h"

static FoExpr *alloc_fo(CtorRegistry *reg, FoKind k) {
    FoExpr *e = (FoExpr *)glorp_calloc(1, sizeof(FoExpr));
    e->kind = k;
    e->id = reg->next_fo_id++;
    return e;
}

static ClosureCtor *find_ctor_for_lam(CtorRegistry *reg, HoExpr *lam) {
    for (int32_t i = 0; i < reg->n_ctors; i++) {
        if (reg->ctors[i].ho_lam == lam) return &reg->ctors[i];
    }
    return NULL;
}

static int32_t find_free_var_index(const ClosureCtor *ctor, int32_t sym) {
    if (!ctor) return -1;
    for (int32_t i = 0; i < ctor->n_free; i++) {
        if (ctor->free_syms[i] == sym) return i;
    }
    return -1;
}

static FoExpr *defunc_expr(HoExpr *e, CtorRegistry *reg, const ClosureCtor *enclosing_ctor) {
    if (!e) return NULL;
    switch (e->kind) {
        case HO_INT: {
            FoExpr *f = alloc_fo(reg, FO_INT);
            f->ival = e->ival;
            return f;
        }
        case HO_BOOL: {
            FoExpr *f = alloc_fo(reg, FO_BOOL);
            f->ival = e->ival;
            return f;
        }
        case HO_VAR: {
            int32_t idx = find_free_var_index(enclosing_ctor, e->sym);
            if (idx >= 0) {
                FoExpr *f = alloc_fo(reg, FO_ENV_FIELD);
                f->field_idx = idx;
                f->sym = e->sym;
                return f;
            }
            FoExpr *f = alloc_fo(reg, FO_VAR);
            f->sym = e->sym;
            return f;
        }
        case HO_LAM: {
            ClosureCtor *c = find_ctor_for_lam(reg, e);
            /* Translate lambda body under the new closure's captured environment */
            c->fo_body = defunc_expr(e->a, reg, c);

            /* Materialize closure construction node with captured free variable expressions */
            FoExpr *f = alloc_fo(reg, FO_CTOR);
            f->tag_or_sig = c->tag_id;
            f->n_fields = c->n_free;
            if (c->n_free > 0) {
                f->fields = (FoExpr **)glorp_calloc((size_t)c->n_free, sizeof(FoExpr *));
                for (int32_t i = 0; i < c->n_free; i++) {
                    int32_t fv_sym = c->free_syms[i];
                    int32_t outer_idx = find_free_var_index(enclosing_ctor, fv_sym);
                    if (outer_idx >= 0) {
                        FoExpr *fld = alloc_fo(reg, FO_ENV_FIELD);
                        fld->field_idx = outer_idx;
                        fld->sym = fv_sym;
                        f->fields[i] = fld;
                    } else {
                        FoExpr *vr = alloc_fo(reg, FO_VAR);
                        vr->sym = fv_sym;
                        f->fields[i] = vr;
                    }
                }
            }
            return f;
        }
        case HO_APP: {
            FoExpr *f = alloc_fo(reg, FO_APPLY);
            f->tag_or_sig = e->sig_hint;
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            f->b = defunc_expr(e->b, reg, enclosing_ctor);
            return f;
        }
        case HO_LET:
        case HO_LETREC: {
            FoExpr *f = alloc_fo(reg, e->kind == HO_LET ? FO_LET : FO_LETREC);
            f->sym = e->sym;
            /* Note: if e->sym shadows a free var in enclosing_ctor, keep it simple: program vars are distinct except param shadowing */
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            f->b = defunc_expr(e->b, reg, enclosing_ctor);
            return f;
        }
        case HO_IF: {
            FoExpr *f = alloc_fo(reg, FO_IF);
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            f->b = defunc_expr(e->b, reg, enclosing_ctor);
            f->c = defunc_expr(e->c, reg, enclosing_ctor);
            return f;
        }
        case HO_BINOP: {
            FoExpr *f = alloc_fo(reg, FO_BINOP);
            f->bop = e->bop;
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            f->b = defunc_expr(e->b, reg, enclosing_ctor);
            return f;
        }
        case HO_PAIR: {
            FoExpr *f = alloc_fo(reg, FO_PAIR);
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            f->b = defunc_expr(e->b, reg, enclosing_ctor);
            return f;
        }
        case HO_FST:
        case HO_SND: {
            FoExpr *f = alloc_fo(reg, e->kind == HO_FST ? FO_FST : FO_SND);
            f->a = defunc_expr(e->a, reg, enclosing_ctor);
            return f;
        }
    }
    return NULL;
}

FoExpr *defunctionalize_program(HoExpr *root, CtorRegistry *reg) {
    return defunc_expr(root, reg, NULL);
}
