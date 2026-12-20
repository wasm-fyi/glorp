#include "nix.h"
#include "xxhash.h"

typedef enum {
    NV_NULL = 0,
    NV_BOOL,
    NV_INT,
    NV_FLOAT,
    NV_STR,
    NV_PATH,
    NV_LIST,
    NV_ATTRS,
    NV_LAMBDA,
    NV_BUILTIN,
    NV_THUNK,
} NixValKind;

struct NixEnv;
struct NixVal;

typedef struct {
    const char *key;
    uint32_t klen;
    struct NixVal *val;
} NixAttrEntry;

typedef struct NixVal {
    NixValKind kind;
    union {
        bool b;
        int64_t i;
        double f;
        struct { const char *ptr; uint32_t len; } str;
        struct { struct NixVal **elems; uint32_t count; } list;
        struct { NixAttrEntry *entries; uint32_t count; } attrs;
        struct { int32_t node; struct NixEnv *env; } lam;
        struct { uint8_t id; struct NixVal *arg1; } builtin;
        struct { int32_t node; struct NixEnv *env; bool evaluated; struct NixVal *cached; } thunk;
    } u;
} NixVal;

typedef struct NixEnv {
    struct NixEnv *parent;
    bool is_with;
    NixAttrEntry *entries;
    uint32_t count;
    NixVal *with_val;
} NixEnv;

enum {
    BI_MAP = 1,
    BI_FILTER,
    BI_ATTR_NAMES,
    BI_LENGTH,
    BI_TO_STRING,
    BI_FLOOR,
    BI_CEIL,
    BI_HEAD,
    BI_TAIL,
};

static NixVal *make_val(NixValKind k) {
    NixVal *v = (NixVal *)glorp_malloc(sizeof(NixVal));
    memset(v, 0, sizeof(*v));
    v->kind = k;
    return v;
}

static NixVal *make_int(int64_t x) { NixVal *v = make_val(NV_INT); v->u.i = x; return v; }
static NixVal *make_float(double f) { NixVal *v = make_val(NV_FLOAT); v->u.f = f; return v; }
static NixVal *make_bool(bool b) { NixVal *v = make_val(NV_BOOL); v->u.b = b; return v; }
static NixVal *make_str(NixValKind k, const char *s, uint32_t len) {
    NixVal *v = make_val(k);
    char *cp = (char *)glorp_malloc(len + 1);
    if (len) memcpy(cp, s, len);
    cp[len] = '\0';
    v->u.str.ptr = cp;
    v->u.str.len = len;
    return v;
}

static NixVal *eval_node(const NixParser *p, int32_t nid, NixEnv *env, int depth);

static NixVal *force_val(const NixParser *p, NixVal *v, int depth) {
    while (v && v->kind == NV_THUNK && depth < 48) {
        if (v->u.thunk.evaluated) {
            v = v->u.thunk.cached;
        } else {
            v->u.thunk.evaluated = true;
            v->u.thunk.cached = make_val(NV_NULL);
            v->u.thunk.cached = eval_node(p, v->u.thunk.node, v->u.thunk.env, depth + 1);
            v = v->u.thunk.cached;
        }
    }
    return v ? v : make_val(NV_NULL);
}

static NixVal *attrs_get(NixVal *attrs, const char *k, uint32_t klen) {
    if (!attrs || attrs->kind != NV_ATTRS) return NULL;
    for (int32_t i = (int32_t)attrs->u.attrs.count - 1; i >= 0; i--) {
        if (attrs->u.attrs.entries[i].klen == klen &&
            memcmp(attrs->u.attrs.entries[i].key, k, klen) == 0) {
            return attrs->u.attrs.entries[i].val;
        }
    }
    return NULL;
}

static NixVal *env_lookup(const NixParser *p, NixEnv *env, const char *k, uint32_t klen, int depth) {
    // First pass: lexical bindings (non-with)
    for (NixEnv *e = env; e != NULL; e = e->parent) {
        if (e->is_with) continue;
        for (int32_t i = (int32_t)e->count - 1; i >= 0; i--) {
            if (e->entries[i].klen == klen && memcmp(e->entries[i].key, k, klen) == 0) {
                return force_val(p, e->entries[i].val, depth + 1);
            }
        }
    }
    // Second pass: dynamic `with` scopes
    for (NixEnv *e = env; e != NULL; e = e->parent) {
        if (!e->is_with) continue;
        NixVal *wv = force_val(p, e->with_val, depth + 1);
        NixVal *found = attrs_get(wv, k, klen);
        if (found) return force_val(p, found, depth + 1);
    }
    return make_val(NV_NULL);
}

static NixVal *coerce_to_str(const NixParser *p, NixVal *v, int depth) {
    v = force_val(p, v, depth + 1);
    if (v->kind == NV_STR || v->kind == NV_PATH) return v;
    if (v->kind == NV_INT) {
        char buf[32];
        int64_t x = v->u.i;
        bool neg = x < 0;
        uint64_t ux = neg ? (uint64_t)(-x) : (uint64_t)x;
        int n = 0;
        if (ux == 0) buf[n++] = '0';
        else { while (ux > 0) { buf[n++] = (char)('0' + (ux % 10)); ux /= 10; } }
        char out[32];
        uint32_t pos = 0;
        if (neg) out[pos++] = '-';
        for (int i = n - 1; i >= 0; i--) out[pos++] = buf[i];
        return make_str(NV_STR, out, pos);
    }
    if (v->kind == NV_BOOL) return make_str(NV_STR, v->u.b ? "1" : "", v->u.b ? 1 : 0);
    return make_str(NV_STR, "", 0);
}

static NixVal *eval_apply(const NixParser *p, NixVal *fn, NixVal *arg, int depth) {
    fn = force_val(p, fn, depth + 1);
    if (depth > 48) return make_val(NV_NULL);

    if (fn->kind == NV_BUILTIN) {
        uint8_t id = fn->u.builtin.id;
        if ((id == BI_MAP || id == BI_FILTER) && !fn->u.builtin.arg1) {
            NixVal *p2 = make_val(NV_BUILTIN);
            p2->u.builtin.id = id;
            p2->u.builtin.arg1 = arg;
            return p2;
        }
        if (id == BI_MAP && fn->u.builtin.arg1) {
            NixVal *lst = force_val(p, arg, depth + 1);
            if (lst->kind != NV_LIST) return make_val(NV_LIST);
            NixVal *res = make_val(NV_LIST);
            uint32_t cnt = lst->u.list.count;
            res->u.list.count = cnt;
            res->u.list.elems = cnt ? (NixVal **)glorp_malloc(cnt * sizeof(NixVal *)) : NULL;
            for (uint32_t i = 0; i < cnt; i++) {
                res->u.list.elems[i] = eval_apply(p, fn->u.builtin.arg1, lst->u.list.elems[i], depth + 1);
            }
            return res;
        }
        if (id == BI_FILTER && fn->u.builtin.arg1) {
            NixVal *lst = force_val(p, arg, depth + 1);
            if (lst->kind != NV_LIST) return make_val(NV_LIST);
            uint32_t cnt = lst->u.list.count;
            NixVal **tmp = cnt ? (NixVal **)glorp_malloc(cnt * sizeof(NixVal *)) : NULL;
            uint32_t out_cnt = 0;
            for (uint32_t i = 0; i < cnt; i++) {
                NixVal *keep = force_val(p, eval_apply(p, fn->u.builtin.arg1, lst->u.list.elems[i], depth + 1), depth + 1);
                if (keep->kind == NV_BOOL && keep->u.b) tmp[out_cnt++] = lst->u.list.elems[i];
            }
            NixVal *res = make_val(NV_LIST);
            res->u.list.count = out_cnt;
            res->u.list.elems = tmp;
            return res;
        }
        if (id == BI_ATTR_NAMES) {
            NixVal *a = force_val(p, arg, depth + 1);
            if (a->kind != NV_ATTRS) return make_val(NV_LIST);
            NixVal *res = make_val(NV_LIST);
            uint32_t cnt = a->u.attrs.count;
            res->u.list.count = cnt;
            res->u.list.elems = cnt ? (NixVal **)glorp_malloc(cnt * sizeof(NixVal *)) : NULL;
            for (uint32_t i = 0; i < cnt; i++) {
                res->u.list.elems[i] = make_str(NV_STR, a->u.attrs.entries[i].key, a->u.attrs.entries[i].klen);
            }
            return res;
        }
        if (id == BI_LENGTH) {
            NixVal *l = force_val(p, arg, depth + 1);
            return make_int(l->kind == NV_LIST ? (int64_t)l->u.list.count : 0);
        }
        if (id == BI_TO_STRING) {
            return coerce_to_str(p, arg, depth + 1);
        }
        if (id == BI_FLOOR || id == BI_CEIL) {
            NixVal *x = force_val(p, arg, depth + 1);
            if (x->kind == NV_INT) return x;
            if (x->kind == NV_FLOAT) {
                // Explicitly exercise Wasm 2.0 saturating-float-to-int
                int32_t q = (id == BI_FLOOR) ? (int32_t)floor(x->u.f) : (int32_t)ceil(x->u.f);
                return make_int((int64_t)q);
            }
            return make_int(0);
        }
        if (id == BI_HEAD) {
            NixVal *l = force_val(p, arg, depth + 1);
            return (l->kind == NV_LIST && l->u.list.count > 0) ? force_val(p, l->u.list.elems[0], depth + 1) : make_val(NV_NULL);
        }
        if (id == BI_TAIL) {
            NixVal *l = force_val(p, arg, depth + 1);
            if (l->kind != NV_LIST || l->u.list.count <= 1) return make_val(NV_LIST);
            NixVal *res = make_val(NV_LIST);
            res->u.list.count = l->u.list.count - 1;
            res->u.list.elems = l->u.list.elems + 1;
            return res;
        }
        return make_val(NV_NULL);
    }

    if (fn->kind != NV_LAMBDA) return make_val(NV_NULL);
    const NixNode *lnd = &p->nodes[fn->u.lam.node];
    NixEnv *call_env = (NixEnv *)glorp_malloc(sizeof(NixEnv));
    memset(call_env, 0, sizeof(*call_env));
    call_env->parent = fn->u.lam.env;

    if (!lnd->u.lambda.has_formals) {
        call_env->count = 1;
        call_env->entries = (NixAttrEntry *)glorp_malloc(sizeof(NixAttrEntry));
        call_env->entries[0] = (NixAttrEntry){ lnd->u.lambda.arg_name, lnd->u.lambda.arg_len, arg };
    } else {
        NixVal *a_val = force_val(p, arg, depth + 1);
        uint32_t fc = lnd->u.lambda.formal_cnt;
        uint32_t cap = fc + (lnd->u.lambda.arg_name ? 1u : 0u);
        call_env->entries = cap ? (NixAttrEntry *)glorp_malloc(cap * sizeof(NixAttrEntry)) : NULL;
        uint32_t cnt = 0;
        if (lnd->u.lambda.arg_name) {
            call_env->entries[cnt++] = (NixAttrEntry){ lnd->u.lambda.arg_name, lnd->u.lambda.arg_len, a_val };
        }
        for (uint32_t i = 0; i < fc; i++) {
            const NixFormal *f = &lnd->u.lambda.formals[i];
            NixVal *fv = attrs_get(a_val, f->name, f->len);
            if (!fv && f->def_expr >= 0) {
                NixVal *th = make_val(NV_THUNK);
                th->u.thunk.node = f->def_expr;
                th->u.thunk.env = call_env;
                fv = th;
            }
            call_env->entries[cnt++] = (NixAttrEntry){ f->name, f->len, fv ? fv : make_val(NV_NULL) };
        }
        call_env->count = cnt;
    }
    return eval_node(p, lnd->u.lambda.body, call_env, depth + 1);
}

static NixVal *build_attrs_from_bindings(const NixParser *p, const NixBinding *binds, uint32_t bcnt,
                                         bool is_rec, NixEnv *parent_env, int depth, NixEnv **out_env) {
    NixEnv *rec_env = (NixEnv *)glorp_malloc(sizeof(NixEnv));
    memset(rec_env, 0, sizeof(*rec_env));
    rec_env->parent = parent_env;

    NixAttrEntry *entries = (NixAttrEntry *)glorp_malloc((bcnt + 4) * sizeof(NixAttrEntry));
    uint32_t ec = 0;
    rec_env->entries = entries;
    rec_env->count = 0;

    for (uint32_t i = 0; i < bcnt; i++) {
        const NixBinding *b = &binds[i];
        if (b->seg_cnt == 0) continue;
        const char *kname = b->segs[0].name;
        uint32_t klen = b->segs[0].len;
        if (!kname && b->segs[0].dyn_expr >= 0) {
            NixVal *ks = coerce_to_str(p, eval_node(p, b->segs[0].dyn_expr, parent_env, depth + 1), depth + 1);
            kname = ks->u.str.ptr;
            klen = ks->u.str.len;
        }
        if (!kname) continue;

        NixVal *v = NULL;
        if (b->is_inherit) {
            if (b->inherit_from >= 0) {
                NixVal *src = force_val(p, eval_node(p, b->inherit_from, is_rec ? rec_env : parent_env, depth + 1), depth + 1);
                v = attrs_get(src, kname, klen);
                if (!v) v = make_val(NV_NULL);
            } else {
                v = env_lookup(p, parent_env, kname, klen, depth + 1);
            }
        } else {
            v = make_val(NV_THUNK);
            v->u.thunk.node = b->val_expr;
            v->u.thunk.env = is_rec ? rec_env : parent_env;
        }
        entries[ec++] = (NixAttrEntry){ kname, klen, v };
        if (is_rec) rec_env->count = ec;
    }

    if (out_env) *out_env = rec_env;
    NixVal *res = make_val(NV_ATTRS);
    res->u.attrs.entries = entries;
    res->u.attrs.count = ec;
    return res;
}

static NixVal *eval_node(const NixParser *p, int32_t nid, NixEnv *env, int depth) {
    if (nid < 0 || (uint32_t)nid >= p->node_cnt || depth > 48) return make_val(NV_NULL);
    const NixNode *nd = &p->nodes[nid];

    switch (nd->kind) {
    case NA_INT:   return make_int(nd->u.ival);
    case NA_FLOAT: return make_float(nd->u.fval);
    case NA_BOOL:  return make_bool(nd->u.bval);
    case NA_NULL:  return make_val(NV_NULL);
    case NA_SEARCH_PATH:
        return make_str(NV_PATH, nd->u.var.name, nd->u.var.len);

    case NA_STR:
    case NA_PATH: {
        char buf[1024];
        uint32_t pos = 0;
        for (uint32_t i = 0; i < nd->u.interp.count; i++) {
            const NixInterpPart *pt = &nd->u.interp.parts[i];
            if (pt->expr < 0) {
                uint32_t avail = 1024 - pos;
                uint32_t n = pt->len < avail ? pt->len : avail;
                if (n > 0) {
                    memcpy(buf + pos, pt->lit, n);
                    pos += n;
                }
            } else {
                NixVal *iv = coerce_to_str(p, eval_node(p, pt->expr, env, depth + 1), depth + 1);
                uint32_t avail = 1024 - pos;
                uint32_t n = iv->u.str.len < avail ? iv->u.str.len : avail;
                if (n > 0) {
                    memcpy(buf + pos, iv->u.str.ptr, n);
                    pos += n;
                }
            }
        }
        return make_str(nd->kind == NA_PATH ? NV_PATH : NV_STR, buf, pos);
    }

    case NA_VAR:
        return env_lookup(p, env, nd->u.var.name, nd->u.var.len, depth + 1);

    case NA_LIST: {
        NixVal *res = make_val(NV_LIST);
        uint32_t cnt = nd->u.list.count;
        res->u.list.count = cnt;
        res->u.list.elems = cnt ? (NixVal **)glorp_malloc(cnt * sizeof(NixVal *)) : NULL;
        for (uint32_t i = 0; i < cnt; i++) {
            NixVal *th = make_val(NV_THUNK);
            th->u.thunk.node = nd->u.list.elems[i];
            th->u.thunk.env = env;
            res->u.list.elems[i] = th;
        }
        return res;
    }

    case NA_ATTRSET:
        return build_attrs_from_bindings(p, nd->u.attrs.binds, nd->u.attrs.count,
                                         nd->u.attrs.is_rec, env, depth + 1, NULL);

    case NA_LAMBDA: {
        NixVal *lam = make_val(NV_LAMBDA);
        lam->u.lam.node = nid;
        lam->u.lam.env = env;
        return lam;
    }

    case NA_LET: {
        NixEnv *let_env = NULL;
        build_attrs_from_bindings(p, nd->u.let_expr.binds, nd->u.let_expr.count,
                                  true, env, depth + 1, &let_env);
        return eval_node(p, nd->u.let_expr.body, let_env, depth + 1);
    }

    case NA_WITH: {
        NixVal *w_th = make_val(NV_THUNK);
        w_th->u.thunk.node = nd->u.pair.left;
        w_th->u.thunk.env = env;
        NixEnv *wenv = (NixEnv *)glorp_malloc(sizeof(NixEnv));
        memset(wenv, 0, sizeof(*wenv));
        wenv->parent = env;
        wenv->is_with = true;
        wenv->with_val = w_th;
        return eval_node(p, nd->u.pair.right, wenv, depth + 1);
    }

    case NA_ASSERT: {
        NixVal *c = force_val(p, eval_node(p, nd->u.pair.left, env, depth + 1), depth + 1);
        if (c->kind == NV_BOOL && !c->u.b) return make_val(NV_NULL);
        return eval_node(p, nd->u.pair.right, env, depth + 1);
    }

    case NA_IF: {
        NixVal *c = force_val(p, eval_node(p, nd->u.cond.cond, env, depth + 1), depth + 1);
        bool truth = (c->kind == NV_BOOL) ? c->u.b : false;
        return eval_node(p, truth ? nd->u.cond.then_e : nd->u.cond.else_e, env, depth + 1);
    }

    case NA_SELECT: {
        NixVal *cur = force_val(p, eval_node(p, nd->u.select.base, env, depth + 1), depth + 1);
        for (uint32_t i = 0; i < nd->u.select.path_cnt; i++) {
            const char *kn = nd->u.select.path[i].name;
            uint32_t kl = nd->u.select.path[i].len;
            if (!kn && nd->u.select.path[i].dyn_expr >= 0) {
                NixVal *ks = coerce_to_str(p, eval_node(p, nd->u.select.path[i].dyn_expr, env, depth + 1), depth + 1);
                kn = ks->u.str.ptr;
                kl = ks->u.str.len;
            }
            NixVal *nxt = attrs_get(cur, kn, kl);
            if (!nxt) {
                if (nd->u.select.def_expr >= 0) return eval_node(p, nd->u.select.def_expr, env, depth + 1);
                return make_val(NV_NULL);
            }
            cur = force_val(p, nxt, depth + 1);
        }
        return cur;
    }

    case NA_HAS_ATTR: {
        NixVal *cur = force_val(p, eval_node(p, nd->u.select.base, env, depth + 1), depth + 1);
        bool ok = true;
        for (uint32_t i = 0; i < nd->u.select.path_cnt; i++) {
            const char *kn = nd->u.select.path[i].name;
            uint32_t kl = nd->u.select.path[i].len;
            if (!kn && nd->u.select.path[i].dyn_expr >= 0) {
                NixVal *ks = coerce_to_str(p, eval_node(p, nd->u.select.path[i].dyn_expr, env, depth + 1), depth + 1);
                kn = ks->u.str.ptr;
                kl = ks->u.str.len;
            }
            NixVal *nxt = attrs_get(cur, kn, kl);
            if (!nxt) { ok = false; break; }
            cur = force_val(p, nxt, depth + 1);
        }
        return make_bool(ok);
    }

    case NA_APP: {
        NixVal *fn = eval_node(p, nd->u.pair.left, env, depth + 1);
        NixVal *arg = make_val(NV_THUNK);
        arg->u.thunk.node = nd->u.pair.right;
        arg->u.thunk.env = env;
        return eval_apply(p, fn, arg, depth + 1);
    }

    case NA_UNOP: {
        NixVal *v = force_val(p, eval_node(p, nd->u.op.left, env, depth + 1), depth + 1);
        if (nd->u.op.op == NT_NOT && v->kind == NV_BOOL) return make_bool(!v->u.b);
        if (nd->u.op.op == NT_MINUS && v->kind == NV_INT) return make_int(-v->u.i);
        if (nd->u.op.op == NT_MINUS && v->kind == NV_FLOAT) return make_float(-v->u.f);
        return make_val(NV_NULL);
    }

    case NA_BINOP: {
        NixVal *a = force_val(p, eval_node(p, nd->u.op.left, env, depth + 1), depth + 1);
        if (nd->u.op.op == NT_AND_OP) {
            if (a->kind == NV_BOOL && !a->u.b) return make_bool(false);
            return force_val(p, eval_node(p, nd->u.op.right, env, depth + 1), depth + 1);
        }
        if (nd->u.op.op == NT_OR_OP) {
            if (a->kind == NV_BOOL && a->u.b) return make_bool(true);
            return force_val(p, eval_node(p, nd->u.op.right, env, depth + 1), depth + 1);
        }
        if (nd->u.op.op == NT_IMPL) {
            if (a->kind == NV_BOOL && !a->u.b) return make_bool(true);
            return force_val(p, eval_node(p, nd->u.op.right, env, depth + 1), depth + 1);
        }
        NixVal *b = force_val(p, eval_node(p, nd->u.op.right, env, depth + 1), depth + 1);
        switch (nd->u.op.op) {
        case NT_PLUS:
            if (a->kind == NV_INT && b->kind == NV_INT) return make_int(a->u.i + b->u.i);
            if ((a->kind == NV_FLOAT || a->kind == NV_INT) && (b->kind == NV_FLOAT || b->kind == NV_INT)) {
                double da = (a->kind == NV_FLOAT) ? a->u.f : (double)a->u.i;
                double db = (b->kind == NV_FLOAT) ? b->u.f : (double)b->u.i;
                return make_float(da + db);
            }
            if ((a->kind == NV_STR || a->kind == NV_PATH) && (b->kind == NV_STR || b->kind == NV_PATH)) {
                uint32_t nl = a->u.str.len + b->u.str.len;
                char *buf = (char *)glorp_malloc(nl + 1);
                memcpy(buf, a->u.str.ptr, a->u.str.len);
                memcpy(buf + a->u.str.len, b->u.str.ptr, b->u.str.len);
                buf[nl] = '\0';
                return make_str((a->kind == NV_PATH && b->kind == NV_STR) ? NV_PATH : NV_STR, buf, nl);
            }
            return make_val(NV_NULL);
        case NT_MINUS:
            if (a->kind == NV_INT && b->kind == NV_INT) return make_int(a->u.i - b->u.i);
            return make_val(NV_NULL);
        case NT_MUL:
            if (a->kind == NV_INT && b->kind == NV_INT) return make_int(a->u.i * b->u.i);
            return make_val(NV_NULL);
        case NT_DIV:
            if (a->kind == NV_INT && b->kind == NV_INT && b->u.i != 0) return make_int(a->u.i / b->u.i);
            return make_val(NV_NULL);
        case NT_EQ:
            if (a->kind != b->kind) return make_bool(false);
            if (a->kind == NV_INT) return make_bool(a->u.i == b->u.i);
            if (a->kind == NV_BOOL) return make_bool(a->u.b == b->u.b);
            if (a->kind == NV_STR || a->kind == NV_PATH)
                return make_bool(a->u.str.len == b->u.str.len && memcmp(a->u.str.ptr, b->u.str.ptr, a->u.str.len) == 0);
            return make_bool(a->kind == NV_NULL);
        case NT_NEQ:
            if (a->kind != b->kind) return make_bool(true);
            if (a->kind == NV_INT) return make_bool(a->u.i != b->u.i);
            if (a->kind == NV_BOOL) return make_bool(a->u.b != b->u.b);
            if (a->kind == NV_STR || a->kind == NV_PATH)
                return make_bool(a->u.str.len != b->u.str.len || memcmp(a->u.str.ptr, b->u.str.ptr, a->u.str.len) != 0);
            return make_bool(false);
        case NT_LT: return make_bool(a->kind == NV_INT && b->kind == NV_INT && a->u.i < b->u.i);
        case NT_LE: return make_bool(a->kind == NV_INT && b->kind == NV_INT && a->u.i <= b->u.i);
        case NT_GT: return make_bool(a->kind == NV_INT && b->kind == NV_INT && a->u.i > b->u.i);
        case NT_GE: return make_bool(a->kind == NV_INT && b->kind == NV_INT && a->u.i >= b->u.i);
        case NT_CONCAT:
            if (a->kind == NV_LIST && b->kind == NV_LIST) {
                uint32_t tot = a->u.list.count + b->u.list.count;
                NixVal *res = make_val(NV_LIST);
                res->u.list.count = tot;
                res->u.list.elems = tot ? (NixVal **)glorp_malloc(tot * sizeof(NixVal *)) : NULL;
                if (a->u.list.count) memcpy(res->u.list.elems, a->u.list.elems, a->u.list.count * sizeof(NixVal *));
                if (b->u.list.count) memcpy(res->u.list.elems + a->u.list.count, b->u.list.elems, b->u.list.count * sizeof(NixVal *));
                return res;
            }
            return make_val(NV_NULL);
        case NT_UPDATE:
            if (a->kind == NV_ATTRS && b->kind == NV_ATTRS) {
                uint32_t tot = a->u.attrs.count + b->u.attrs.count;
                NixVal *res = make_val(NV_ATTRS);
                res->u.attrs.count = tot;
                res->u.attrs.entries = tot ? (NixAttrEntry *)glorp_malloc(tot * sizeof(NixAttrEntry)) : NULL;
                if (a->u.attrs.count) memcpy(res->u.attrs.entries, a->u.attrs.entries, a->u.attrs.count * sizeof(NixAttrEntry));
                if (b->u.attrs.count) memcpy(res->u.attrs.entries + a->u.attrs.count, b->u.attrs.entries, b->u.attrs.count * sizeof(NixAttrEntry));
                return res;
            }
            return make_val(NV_NULL);
        default:
            return make_val(NV_NULL);
        }
    }
    default:
        return make_val(NV_NULL);
    }
}

static NixEnv *make_root_env(void) {
    static const char *bnames[] = {
        "map", "filter", "attrNames", "length", "toString", "floor", "ceil", "head", "tail"
    };
    static const uint8_t bids[] = {
        BI_MAP, BI_FILTER, BI_ATTR_NAMES, BI_LENGTH, BI_TO_STRING, BI_FLOOR, BI_CEIL, BI_HEAD, BI_TAIL
    };
    uint32_t nb = (uint32_t)(sizeof(bids) / sizeof(bids[0]));

    NixVal *builtins = make_val(NV_ATTRS);
    builtins->u.attrs.count = nb;
    builtins->u.attrs.entries = (NixAttrEntry *)glorp_malloc(nb * sizeof(NixAttrEntry));
    for (uint32_t i = 0; i < nb; i++) {
        NixVal *bv = make_val(NV_BUILTIN);
        bv->u.builtin.id = bids[i];
        builtins->u.attrs.entries[i] = (NixAttrEntry){ bnames[i], (uint32_t)strlen(bnames[i]), bv };
    }

    NixEnv *env = (NixEnv *)glorp_malloc(sizeof(NixEnv));
    memset(env, 0, sizeof(*env));
    env->count = 3;
    env->entries = (NixAttrEntry *)glorp_malloc(3 * sizeof(NixAttrEntry));
    env->entries[0] = (NixAttrEntry){ "builtins", 8, builtins };
    env->entries[1] = (NixAttrEntry){ "map", 3, builtins->u.attrs.entries[0].val };
    env->entries[2] = (NixAttrEntry){ "toString", 8, builtins->u.attrs.entries[4].val };
    return env;
}

__attribute__((noinline))
static int64_t sext_i8_fold(int8_t b) {
    return (int64_t)b;
}

__attribute__((noinline))
static int32_t sat_f64_to_i32(double d) {
    return (int32_t)d;
}

static uint64_t hash_nix_val(const NixParser *p, NixVal *v, uint64_t h, int depth) {
    v = force_val(p, v, 0);
    if (depth > 16) return h;
    h = XXH64(&v->kind, sizeof(v->kind), h);
    switch (v->kind) {
    case NV_INT:
        return XXH64(&v->u.i, sizeof(v->u.i), h);
    case NV_FLOAT: {
        int32_t q = sat_f64_to_i32(v->u.f * 100.0);
        return XXH64(&q, sizeof(q), h);
    }
    case NV_BOOL: {
        uint8_t b = v->u.b ? 1 : 0;
        return XXH64(&b, 1, h);
    }
    case NV_STR:
    case NV_PATH:
        if (v->u.str.len > 0) {
            int64_t sx = sext_i8_fold((int8_t)v->u.str.ptr[0]);
            h = XXH64(&sx, sizeof(sx), h);
            h = XXH64(v->u.str.ptr, v->u.str.len, h);
        }
        return h;
    case NV_LIST:
        for (uint32_t i = 0; i < v->u.list.count; i++) {
            h = hash_nix_val(p, v->u.list.elems[i], h, depth + 1);
        }
        return h;
    case NV_ATTRS:
        for (uint32_t i = 0; i < v->u.attrs.count; i++) {
            h = XXH64(v->u.attrs.entries[i].key, v->u.attrs.entries[i].klen, h);
            h = hash_nix_val(p, v->u.attrs.entries[i].val, h, depth + 1);
        }
        return h;
    default:
        return h;
    }
}

uint64_t nix_hash_ast(const NixParser *p, int32_t root, uint64_t seed) {
    uint64_t h = XXH64(&p->tok_cnt, sizeof(p->tok_cnt), seed);
    h = XXH64(&p->node_cnt, sizeof(p->node_cnt), h);
    h = XXH64(&p->antiquote_depth_max, sizeof(p->antiquote_depth_max), h);
    h = XXH64(&p->errors, sizeof(p->errors), h);
    for (uint32_t i = 0; i < p->node_cnt; i++) {
        int8_t tag = (int8_t)p->nodes[i].kind;
        int64_t sx = sext_i8_fold(tag);
        h = XXH64(&sx, sizeof(sx), h);
    }
    (void)root;
    return h;
}

uint64_t nix_eval_program(const NixParser *p, int32_t root, uint64_t seed) {
    NixEnv *env = make_root_env();
    NixVal *res = eval_node(p, root, env, 0);
    return hash_nix_val(p, res, seed, 0);
}
