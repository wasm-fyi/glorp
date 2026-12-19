#include "effects.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

typedef struct {
    char name[16];
    int32_t ty_id;
    int level;
    int poly;
} EnvBinding;

typedef struct {
    EnvBinding bindings[64];
    int count;
    int32_t state_ty_id;
} TypeEnv;

static const EffOpSig *lookup_op(const EffRegistry *reg, int eff_label, int op_id) {
    for (int i = 0; i < reg->num_ops; i++) {
        if (reg->ops[i].eff_label == eff_label && reg->ops[i].op_id == op_id) {
            return &reg->ops[i];
        }
    }
    return NULL;
}

static int32_t env_lookup(const TypeEnv *env, const char *name, int level) {
    for (int i = env->count - 1; i >= 0; i--) {
        if (strcmp(env->bindings[i].name, name) == 0) {
            (void)level;
            return env->bindings[i].ty_id;
        }
    }
    return -1;
}

static void env_push(TypeEnv *env, const char *name, int32_t ty_id, int level, int poly) {
    if (env->count < 64) {
        EnvBinding *b = &env->bindings[env->count++];
        strncpy(b->name, name, 15);
        b->name[15] = '\0';
        b->ty_id = ty_id;
        b->level = level;
        b->poly = poly;
    }
}

static int32_t infer_expr(const Expr *e, const EffRegistry *reg, TypeEnv *env, int32_t ambient_row, int level, int *ok) {
    if (!e || !*ok) return gc_ty_prim(PRIM_UNIT);

    switch (e->kind) {
        case EXPR_LIT_INT:
            return gc_ty_prim(PRIM_INT);
        case EXPR_LIT_BOOL:
            return gc_ty_prim(PRIM_BOOL);
        case EXPR_LIT_UNIT:
            return gc_ty_prim(PRIM_UNIT);
        case EXPR_LIT_STR:
            return gc_ty_prim(PRIM_STR);
        case EXPR_VAR: {
            int32_t found = env_lookup(env, e->u.name, level);
            if (found < 0) {
                /* Fresh polymorphic variable for unbound symbol fallback */
                return gc_ty_var(level);
            }
            return found;
        }
        case EXPR_LAM: {
            int32_t p_ty = gc_ty_var(level + 1);
            int32_t fn_row = gc_row_var(level + 1);
            int saved = env->count;
            env_push(env, e->u.lam.param, p_ty, level + 1, 0);
            int32_t r_ty = infer_expr(e->u.lam.body, reg, env, fn_row, level + 1, ok);
            env->count = saved;
            return gc_ty_arrow(p_ty, r_ty, fn_row);
        }
        case EXPR_APP: {
            int32_t fn_ty = infer_expr(e->u.app.fn, reg, env, ambient_row, level, ok);
            int32_t arg_ty = infer_expr(e->u.app.arg, reg, env, ambient_row, level, ok);
            int32_t res_ty = gc_ty_var(level);
            int32_t arr_ty = gc_ty_arrow(arg_ty, res_ty, ambient_row);
            if (!gc_unify_ty(fn_ty, arr_ty)) *ok = 0;
            return res_ty;
        }
        case EXPR_LET: {
            int32_t rhs_ty = infer_expr(e->u.let.rhs, reg, env, ambient_row, level + 1, ok);
            int saved = env->count;
            env_push(env, e->u.let.name, rhs_ty, level, 1);
            int32_t body_ty = infer_expr(e->u.let.body, reg, env, ambient_row, level, ok);
            env->count = saved;
            return body_ty;
        }
        case EXPR_IF: {
            int32_t ct = infer_expr(e->u.if_expr.cond, reg, env, ambient_row, level, ok);
            if (!gc_unify_ty(ct, gc_ty_prim(PRIM_BOOL))) *ok = 0;
            int32_t tt = infer_expr(e->u.if_expr.then_br, reg, env, ambient_row, level, ok);
            int32_t ft = infer_expr(e->u.if_expr.else_br, reg, env, ambient_row, level, ok);
            if (!gc_unify_ty(tt, ft)) *ok = 0;
            return tt;
        }
        case EXPR_BINOP: {
            int32_t lt = infer_expr(e->u.binop.lhs, reg, env, ambient_row, level, ok);
            int32_t rt = infer_expr(e->u.binop.rhs, reg, env, ambient_row, level, ok);
            if (!gc_unify_ty(lt, gc_ty_prim(PRIM_INT))) *ok = 0;
            if (!gc_unify_ty(rt, gc_ty_prim(PRIM_INT))) *ok = 0;
            if (e->u.binop.op == '=') return gc_ty_prim(PRIM_BOOL);
            return gc_ty_prim(PRIM_INT);
        }
        case EXPR_SEQ: {
            (void)infer_expr(e->u.seq.first, reg, env, ambient_row, level, ok);
            return infer_expr(e->u.seq.second, reg, env, ambient_row, level, ok);
        }
        case EXPR_PERFORM: {
            int32_t arg_ty = infer_expr(e->u.perform.arg, reg, env, ambient_row, level, ok);
            const EffOpSig *sig = lookup_op(reg, e->u.perform.eff_label, e->u.perform.op_id);
            int32_t exp_arg = sig ? (sig->poly_state && e->u.perform.op_id == 1 ? env->state_ty_id : gc_ty_prim(sig->arg_prim))
                                  : gc_ty_var(level);
            int32_t exp_res = sig ? (sig->poly_state && e->u.perform.op_id == 0 ? env->state_ty_id : gc_ty_prim(sig->res_prim))
                                  : gc_ty_var(level);
            if (!gc_unify_ty(arg_ty, exp_arg)) *ok = 0;

            /* Row constraint: ambient_row ~ <eff_label : payload | tail_var> */
            int32_t tail = gc_row_var(level);
            int32_t payload = (e->u.perform.eff_label == EFF_STATE) ? env->state_ty_id : exp_arg;
            int32_t req_row = gc_row_ext(e->u.perform.eff_label, payload, tail);
            if (!gc_unify_row(ambient_row, req_row)) *ok = 0;
            return exp_res;
        }
        case EXPR_HANDLE: {
            /* Body executes under an extended row <HandledEff1, ... | ambient_row> */
            int32_t body_row = ambient_row;
            int32_t clause_payload[4];
            for (int i = e->u.handle.num_clauses - 1; i >= 0; i--) {
                int eff = e->u.handle.clauses[i].eff_label;
                int32_t pty = (eff == EFF_STATE) ? env->state_ty_id : gc_ty_var(level + 1);
                clause_payload[i] = pty;
                body_row = gc_row_ext(eff, pty, body_row);
            }
            int32_t body_ty = infer_expr(e->u.handle.body, reg, env, body_row, level + 1, ok);

            int32_t out_ty = body_ty;
            if (e->u.handle.ret_body) {
                int saved = env->count;
                env_push(env, e->u.handle.ret_name, body_ty, level + 1, 0);
                out_ty = infer_expr(e->u.handle.ret_body, reg, env, ambient_row, level + 1, ok);
                env->count = saved;
            }

            for (int i = 0; i < e->u.handle.num_clauses; i++) {
                const HandlerClause *hc = &e->u.handle.clauses[i];
                const EffOpSig *sig = lookup_op(reg, hc->eff_label, hc->op_id);
                int32_t op_arg = sig ? (sig->poly_state && hc->op_id == 1 ? env->state_ty_id : gc_ty_prim(sig->arg_prim))
                                     : clause_payload[i];
                int32_t op_res = sig ? (sig->poly_state && hc->op_id == 0 ? env->state_ty_id : gc_ty_prim(sig->res_prim))
                                     : gc_ty_var(level + 1);
                int32_t k_ty = gc_ty_arrow(op_res, out_ty, ambient_row);

                int saved = env->count;
                env_push(env, hc->arg_name, op_arg, level + 1, 0);
                env_push(env, hc->k_name, k_ty, level + 1, 0);
                int32_t c_ty = infer_expr(hc->body, reg, env, ambient_row, level + 1, ok);
                env->count = saved;
                if (!gc_unify_ty(c_ty, out_ty)) *ok = 0;
            }
            return out_ty;
        }
    }
    return gc_ty_prim(PRIM_UNIT);
}

uint64_t infer_program_type(const Expr *prog, const EffRegistry *reg, int32_t *out_ty, int32_t *out_row, int *out_ok) {
    TypeEnv env;
    memset(&env, 0, sizeof(env));
    env.state_ty_id = gc_ty_prim(PRIM_INT);

    /* Builtin helper: inc : Int -> Int ! <e> */
    int32_t pure_row = gc_row_var(0);
    env_push(&env, "inc", gc_ty_arrow(gc_ty_prim(PRIM_INT), gc_ty_prim(PRIM_INT), pure_row), 0, 1);

    int ok = 1;
    int32_t top_row = gc_row_var(0);
    int32_t top_ty = infer_expr(prog, reg, &env, top_row, 0, &ok);

    if (out_ty) *out_ty = top_ty;
    if (out_row) *out_row = top_row;
    if (out_ok) *out_ok = ok;

    uint8_t ser_buf[256];
    int32_t ser_len = gc_serialize_ty(top_ty, ser_buf, (int32_t)sizeof(ser_buf));
    uint64_t h = XXH64(ser_buf, (size_t)ser_len, 0x9e3779b97f4a7c15ULL);
    uint32_t meta[4] = {
        (uint32_t)ok,
        (uint32_t)gc_hash_ty(top_ty),
        (uint32_t)gc_hash_row(top_row),
        (uint32_t)gc_node_count()
    };
    h ^= XXH64(meta, sizeof(meta), h);
    return h;
}
