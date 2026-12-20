#include "eval.h"
#include "glorp_shim.h"

uint32_t hash_ident_cstr(const char *s) {
    uint32_t h = 2166136261u;
    while (*s) {
        h ^= (uint32_t)(uint8_t)(*s++);
        h *= 16777619u;
    }
    return h;
}

EvalEnv *eval_env_create(void) {
    EvalEnv *env = (EvalEnv *)glorp_malloc(sizeof(EvalEnv));
    env->cap = 64;
    env->count = 0;
    env->eval_errors = 0;
    env->slots = (EnvSlot *)glorp_calloc(env->cap, sizeof(EnvSlot));
    return env;
}

static EnvSlot *find_or_insert(EvalEnv *env, uint32_t h, int create) {
    for (uint32_t i = 0; i < env->count; i++) {
        if (env->slots[i].hash == h) return &env->slots[i];
    }
    if (!create) return NULL;
    if (env->count >= env->cap) {
        env->cap *= 2;
        env->slots = (EnvSlot *)glorp_realloc(env->slots, env->cap * sizeof(EnvSlot));
    }
    EnvSlot *s = &env->slots[env->count++];
    s->hash = h;
    s->val = (DslValue){ 0, 0, NULL, 0 };
    return s;
}

static int64_t pow_i64(int64_t base, int64_t exp) {
    if (exp < 0) return 0;
    int64_t res = 1;
    uint64_t e = (uint64_t)exp;
    while (e > 0) {
        if (e & 1) res *= base;
        e >>= 1;
        if (e > 0) base *= base;
    }
    return res;
}

static int64_t *resolve_lvalue(EvalEnv *env, const AstNode *n) {
    if (!n) return NULL;
    if (n->kind == AST_IDENT) {
        EnvSlot *s = find_or_insert(env, n->ident_hash, 1);
        return &s->val.scalar;
    }
    if (n->kind == AST_INDEX && n->left && n->left->kind == AST_IDENT) {
        EnvSlot *s = find_or_insert(env, n->left->ident_hash, 0);
        DslValue iv = eval_ast(env, n->right);
        if (!s || !s->val.is_array || iv.scalar < 0 || (uint64_t)iv.scalar >= s->val.len) {
            env->eval_errors++;
            return NULL;
        }
        return &s->val.elems[iv.scalar];
    }
    return NULL;
}

static DslValue call_builtin(EvalEnv *env, uint32_t fn_hash, const AstNode *n) {
    int64_t args[8] = {0};
    DslValue arg0 = {0};
    for (uint16_t i = 0; i < n->item_count && i < 8; i++) {
        DslValue v = eval_ast(env, n->items[i]);
        if (i == 0) arg0 = v;
        args[i] = v.scalar;
    }
    DslValue out = { 0, 0, NULL, 0 };
    if (fn_hash == hash_ident_cstr("min")) {
        out.scalar = (n->item_count >= 2 && args[1] < args[0]) ? args[1] : args[0];
    } else if (fn_hash == hash_ident_cstr("max")) {
        out.scalar = (n->item_count >= 2 && args[1] > args[0]) ? args[1] : args[0];
    } else if (fn_hash == hash_ident_cstr("clamp") && n->item_count >= 3) {
        int64_t x = args[0], lo = args[1], hi = args[2];
        out.scalar = (x < lo) ? lo : ((x > hi) ? hi : x);
    } else if (fn_hash == hash_ident_cstr("abs")) {
        out.scalar = args[0] < 0 ? -args[0] : args[0];
    } else if (fn_hash == hash_ident_cstr("powi") && n->item_count >= 2) {
        out.scalar = pow_i64(args[0], args[1]);
    } else if (fn_hash == hash_ident_cstr("mix") && n->item_count >= 2) {
        uint64_t h = glorp_fnv1a64_u64((uint64_t)args[0], (uint64_t)args[1]);
        out.scalar = (int64_t)(h & 0x7FFFFFFFULL);
    } else if (fn_hash == hash_ident_cstr("sum") && n->item_count >= 1 && arg0.is_array) {
        int64_t s = 0;
        for (uint16_t i = 0; i < arg0.len; i++) s += arg0.elems[i];
        out.scalar = s;
    } else if (fn_hash == hash_ident_cstr("len") && n->item_count >= 1 && arg0.is_array) {
        out.scalar = (int64_t)arg0.len;
    } else {
        env->eval_errors++;
    }
    return out;
}

DslValue eval_ast(EvalEnv *env, const AstNode *n) {
    DslValue res = { 0, 0, NULL, 0 };
    if (!n) return res;

    switch (n->kind) {
        case AST_INT:
            res.scalar = n->val;
            return res;

        case AST_IDENT: {
            EnvSlot *s = find_or_insert(env, n->ident_hash, 0);
            if (!s) { env->eval_errors++; return res; }
            return s->val;
        }

        case AST_ARRAY_LIT: {
            res.is_array = 1;
            res.len = n->item_count;
            res.elems = (int64_t *)glorp_malloc((n->item_count ? n->item_count : 1) * sizeof(int64_t));
            for (uint16_t i = 0; i < n->item_count; i++) {
                res.elems[i] = eval_ast(env, n->items[i]).scalar;
            }
            return res;
        }

        case AST_ASSIGN: {
            DslValue rv = eval_ast(env, n->right);
            if (n->left && n->left->kind == AST_IDENT) {
                EnvSlot *s = find_or_insert(env, n->left->ident_hash, 1);
                s->val = rv;
                return rv;
            }
            int64_t *lv = resolve_lvalue(env, n->left);
            if (lv) *lv = rv.scalar;
            return rv;
        }

        case AST_UNARY: {
            if (n->op == TOK_PLUSPLUS || n->op == TOK_MINUSMINUS) {
                int64_t *lv = resolve_lvalue(env, n->left);
                if (!lv) { env->eval_errors++; return res; }
                *lv += (n->op == TOK_PLUSPLUS) ? 1 : -1;
                res.scalar = *lv;
                return res;
            }
            int64_t v = eval_ast(env, n->left).scalar;
            if (n->op == TOK_MINUS) res.scalar = -v;
            else if (n->op == TOK_PLUS) res.scalar = v;
            else if (n->op == TOK_BANG) res.scalar = (v == 0) ? 1 : 0;
            else if (n->op == TOK_TILDE) res.scalar = ~v;
            return res;
        }

        case AST_POSTFIX: {
            int64_t *lv = resolve_lvalue(env, n->left);
            if (!lv) { env->eval_errors++; return res; }
            res.scalar = *lv;
            *lv += (n->op == TOK_PLUSPLUS) ? 1 : -1;
            return res;
        }

        case AST_TERNARY: {
            int64_t cond = eval_ast(env, n->left).scalar;
            return cond ? eval_ast(env, n->right) : eval_ast(env, n->extra);
        }

        case AST_CALL:
            if (n->left && n->left->kind == AST_IDENT) {
                return call_builtin(env, n->left->ident_hash, n);
            }
            env->eval_errors++;
            return res;

        case AST_INDEX: {
            DslValue arr = eval_ast(env, n->left);
            DslValue idx = eval_ast(env, n->right);
            if (!arr.is_array || idx.scalar < 0 || (uint64_t)idx.scalar >= arr.len) {
                env->eval_errors++;
                return res;
            }
            res.scalar = arr.elems[idx.scalar];
            return res;
        }

        case AST_BINARY: {
            if (n->op == TOK_ANDAND) {
                res.scalar = eval_ast(env, n->left).scalar ? (eval_ast(env, n->right).scalar != 0) : 0;
                return res;
            }
            if (n->op == TOK_OROR) {
                res.scalar = eval_ast(env, n->left).scalar ? 1 : (eval_ast(env, n->right).scalar != 0);
                return res;
            }
            int64_t a = eval_ast(env, n->left).scalar;
            int64_t b = eval_ast(env, n->right).scalar;
            switch (n->op) {
                case TOK_PLUS:    res.scalar = a + b; break;
                case TOK_MINUS:   res.scalar = a - b; break;
                case TOK_STAR:    res.scalar = a * b; break;
                case TOK_SLASH:   res.scalar = (b != 0) ? (a / b) : 0; break;
                case TOK_PERCENT: res.scalar = (b != 0) ? (a % b) : 0; break;
                case TOK_POW:     res.scalar = pow_i64(a, b); break;
                case TOK_SHL:     res.scalar = a << (b & 63); break;
                case TOK_SHR:     res.scalar = a >> (b & 63); break;
                case TOK_AMP:     res.scalar = a & b; break;
                case TOK_CARET:   res.scalar = a ^ b; break;
                case TOK_PIPE:    res.scalar = a | b; break;
                case TOK_EQEQ:    res.scalar = (a == b); break;
                case TOK_NE:      res.scalar = (a != b); break;
                case TOK_LT:      res.scalar = (a < b); break;
                case TOK_LE:      res.scalar = (a <= b); break;
                case TOK_GT:      res.scalar = (a > b); break;
                case TOK_GE:      res.scalar = (a >= b); break;
                default: break;
            }
            return res;
        }

        default:
            return res;
    }
}
