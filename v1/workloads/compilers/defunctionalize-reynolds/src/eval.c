#include "ast.h"

typedef enum {
    VAL_INT = 1,
    VAL_BOOL,
    VAL_PAIR,
    VAL_HO_CLOS,
    VAL_FO_CTOR
} ValKind;

typedef struct Val Val;
typedef struct EnvFrame EnvFrame;

struct EnvFrame {
    int32_t sym;
    Val *val;
    EnvFrame *next;
};

struct Val {
    ValKind kind;
    int64_t ival;
    Val *fst;
    Val *snd;
    /* Higher-order closure */
    HoExpr *lam;
    EnvFrame *clos_env;
    /* First-order defunctionalized tagged closure record */
    int32_t ctor_tag;
    Val **ctor_fields;
    int32_t n_fields;
};

static Val *make_int_val(int64_t v) {
    Val *r = (Val *)glorp_malloc(sizeof(Val));
    r->kind = VAL_INT;
    r->ival = v;
    return r;
}

static Val *make_bool_val(bool b) {
    Val *r = (Val *)glorp_malloc(sizeof(Val));
    r->kind = VAL_BOOL;
    r->ival = b ? 1 : 0;
    return r;
}

static Val *make_pair_val(Val *a, Val *b) {
    Val *r = (Val *)glorp_malloc(sizeof(Val));
    r->kind = VAL_PAIR;
    r->fst = a;
    r->snd = b;
    return r;
}

static EnvFrame *env_extend(EnvFrame *env, int32_t sym, Val *v) {
    EnvFrame *f = (EnvFrame *)glorp_malloc(sizeof(EnvFrame));
    f->sym = sym;
    f->val = v;
    f->next = env;
    return f;
}

static Val *env_lookup(EnvFrame *env, int32_t sym) {
    for (EnvFrame *f = env; f != NULL; f = f->next) {
        if (f->sym == sym) return f->val;
    }
    return NULL;
}

static Val *eval_binop(BinOp op, Val *l, Val *r, bool *ok) {
    if (!l || !r) { *ok = false; return NULL; }
    switch (op) {
        case BIN_ADD: return make_int_val(l->ival + r->ival);
        case BIN_SUB: return make_int_val(l->ival - r->ival);
        case BIN_MUL: return make_int_val(l->ival * r->ival);
        case BIN_EQ:  return make_bool_val(l->ival == r->ival);
        case BIN_LT:  return make_bool_val(l->ival < r->ival);
    }
    *ok = false;
    return NULL;
}

static Val *eval_ho(HoExpr *e, EnvFrame *env, int32_t *steps, bool *ok) {
    if (!*ok || !e || ++(*steps) > MAX_EVAL_STEPS) { *ok = false; return NULL; }
    switch (e->kind) {
        case HO_INT:  return make_int_val(e->ival);
        case HO_BOOL: return make_bool_val(e->ival != 0);
        case HO_VAR: {
            Val *v = env_lookup(env, e->sym);
            if (!v) *ok = false;
            return v;
        }
        case HO_LAM: {
            Val *c = (Val *)glorp_malloc(sizeof(Val));
            c->kind = VAL_HO_CLOS;
            c->lam = e;
            c->clos_env = env;
            return c;
        }
        case HO_APP: {
            Val *fn = eval_ho(e->a, env, steps, ok);
            Val *arg = eval_ho(e->b, env, steps, ok);
            if (!*ok || !fn || fn->kind != VAL_HO_CLOS) { *ok = false; return NULL; }
            EnvFrame *nenv = env_extend(fn->clos_env, fn->lam->sym, arg);
            return eval_ho(fn->lam->a, nenv, steps, ok);
        }
        case HO_LET: {
            Val *v = eval_ho(e->a, env, steps, ok);
            if (!*ok) return NULL;
            return eval_ho(e->b, env_extend(env, e->sym, v), steps, ok);
        }
        case HO_LETREC: {
            EnvFrame *rec_env = env_extend(env, e->sym, NULL);
            Val *v = eval_ho(e->a, rec_env, steps, ok);
            if (!*ok) return NULL;
            rec_env->val = v;
            return eval_ho(e->b, rec_env, steps, ok);
        }
        case HO_IF: {
            Val *c = eval_ho(e->a, env, steps, ok);
            if (!*ok || !c) { *ok = false; return NULL; }
            return c->ival ? eval_ho(e->b, env, steps, ok) : eval_ho(e->c, env, steps, ok);
        }
        case HO_BINOP: {
            Val *l = eval_ho(e->a, env, steps, ok);
            Val *r = eval_ho(e->b, env, steps, ok);
            return eval_binop(e->bop, l, r, ok);
        }
        case HO_PAIR: {
            Val *l = eval_ho(e->a, env, steps, ok);
            Val *r = eval_ho(e->b, env, steps, ok);
            if (!*ok) return NULL;
            return make_pair_val(l, r);
        }
        case HO_FST: {
            Val *p = eval_ho(e->a, env, steps, ok);
            if (!*ok || !p || p->kind != VAL_PAIR) { *ok = false; return NULL; }
            return p->fst;
        }
        case HO_SND: {
            Val *p = eval_ho(e->a, env, steps, ok);
            if (!*ok || !p || p->kind != VAL_PAIR) { *ok = false; return NULL; }
            return p->snd;
        }
    }
    *ok = false;
    return NULL;
}

int64_t eval_ho_program(HoExpr *root, bool *ok) {
    *ok = true;
    int32_t steps = 0;
    Val *v = eval_ho(root, NULL, &steps, ok);
    if (!*ok || !v || v->kind != VAL_INT) {
        *ok = false;
        return 0;
    }
    return v->ival;
}

/* First-order defunctionalized evaluator: zero closures, tagged apply switch dispatchers */
static Val *eval_fo(FoExpr *e, EnvFrame *env, Val *cur_ctor, EnvFrame *top_rec_env,
                    CtorRegistry *reg, int32_t *steps, bool *ok);

static Val *apply_switch_dispatch(int32_t sig_class, Val *ctor_val, Val *arg,
                                  EnvFrame *top_rec_env, CtorRegistry *reg,
                                  int32_t *steps, bool *ok) {
    if (!ctor_val || ctor_val->kind != VAL_FO_CTOR) { *ok = false; return NULL; }

    /* Verify tag belongs to the specialized apply_<sig_class> switch */
    ApplyDispatcher *disp = NULL;
    for (int32_t i = 0; i < reg->n_dispatchers; i++) {
        if (reg->dispatchers[i].sig_class == sig_class) {
            disp = &reg->dispatchers[i];
            break;
        }
    }
    if (!disp) { *ok = false; return NULL; }

    int32_t matched_tag = -1;
    for (int32_t i = 0; i < disp->n_ctors; i++) {
        if (disp->ctor_tags[i] == ctor_val->ctor_tag) {
            matched_tag = ctor_val->ctor_tag;
            break;
        }
    }
    if (matched_tag < 0 || matched_tag >= reg->n_ctors) { *ok = false; return NULL; }

    ClosureCtor *c = &reg->ctors[matched_tag];
    EnvFrame *call_env = env_extend(top_rec_env, c->param_sym, arg);
    return eval_fo(c->fo_body, call_env, ctor_val, top_rec_env, reg, steps, ok);
}

static Val *eval_fo(FoExpr *e, EnvFrame *env, Val *cur_ctor, EnvFrame *top_rec_env,
                    CtorRegistry *reg, int32_t *steps, bool *ok) {
    if (!*ok || !e || ++(*steps) > MAX_EVAL_STEPS) { *ok = false; return NULL; }
    switch (e->kind) {
        case FO_INT:  return make_int_val(e->ival);
        case FO_BOOL: return make_bool_val(e->ival != 0);
        case FO_VAR: {
            Val *v = env_lookup(env, e->sym);
            if (!v) *ok = false;
            return v;
        }
        case FO_ENV_FIELD: {
            if (!cur_ctor || cur_ctor->kind != VAL_FO_CTOR ||
                e->field_idx < 0 || e->field_idx >= cur_ctor->n_fields) {
                *ok = false;
                return NULL;
            }
            return cur_ctor->ctor_fields[e->field_idx];
        }
        case FO_CTOR: {
            Val *c = (Val *)glorp_malloc(sizeof(Val));
            c->kind = VAL_FO_CTOR;
            c->ctor_tag = e->tag_or_sig;
            c->n_fields = e->n_fields;
            c->ctor_fields = NULL;
            if (e->n_fields > 0) {
                c->ctor_fields = (Val **)glorp_malloc((size_t)e->n_fields * sizeof(Val *));
                for (int32_t i = 0; i < e->n_fields; i++) {
                    c->ctor_fields[i] = eval_fo(e->fields[i], env, cur_ctor, top_rec_env, reg, steps, ok);
                    if (!*ok) return NULL;
                }
            }
            return c;
        }
        case FO_APPLY: {
            Val *fn = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            Val *arg = eval_fo(e->b, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok) return NULL;
            return apply_switch_dispatch(e->tag_or_sig, fn, arg, top_rec_env, reg, steps, ok);
        }
        case FO_LET: {
            Val *v = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok) return NULL;
            return eval_fo(e->b, env_extend(env, e->sym, v), cur_ctor, top_rec_env, reg, steps, ok);
        }
        case FO_LETREC: {
            EnvFrame *rec_env = env_extend(env, e->sym, NULL);
            EnvFrame *rec_top = env_extend(top_rec_env, e->sym, NULL);
            Val *v = eval_fo(e->a, rec_env, cur_ctor, rec_top, reg, steps, ok);
            if (!*ok) return NULL;
            rec_env->val = v;
            rec_top->val = v;
            return eval_fo(e->b, rec_env, cur_ctor, rec_top, reg, steps, ok);
        }
        case FO_IF: {
            Val *c = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok || !c) { *ok = false; return NULL; }
            return c->ival
                ? eval_fo(e->b, env, cur_ctor, top_rec_env, reg, steps, ok)
                : eval_fo(e->c, env, cur_ctor, top_rec_env, reg, steps, ok);
        }
        case FO_BINOP: {
            Val *l = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            Val *r = eval_fo(e->b, env, cur_ctor, top_rec_env, reg, steps, ok);
            return eval_binop(e->bop, l, r, ok);
        }
        case FO_PAIR: {
            Val *l = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            Val *r = eval_fo(e->b, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok) return NULL;
            return make_pair_val(l, r);
        }
        case FO_FST: {
            Val *p = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok || !p || p->kind != VAL_PAIR) { *ok = false; return NULL; }
            return p->fst;
        }
        case FO_SND: {
            Val *p = eval_fo(e->a, env, cur_ctor, top_rec_env, reg, steps, ok);
            if (!*ok || !p || p->kind != VAL_PAIR) { *ok = false; return NULL; }
            return p->snd;
        }
    }
    *ok = false;
    return NULL;
}

int64_t eval_fo_program(FoExpr *root, CtorRegistry *reg, bool *ok) {
    *ok = true;
    int32_t steps = 0;
    Val *v = eval_fo(root, NULL, NULL, NULL, reg, &steps, ok);
    if (!*ok || !v || v->kind != VAL_INT) {
        *ok = false;
        return 0;
    }
    return v->ival;
}
