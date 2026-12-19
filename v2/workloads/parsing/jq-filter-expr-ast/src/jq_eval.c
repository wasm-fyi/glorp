#include "jq.h"
#include "xxhash.h"

#define MAX_VARS 16

typedef struct {
    const char *name;
    uint32_t len;
    JqVal val;
} JqVarBind;

typedef struct {
    const JqParser *p;
    JqVarBind vars[MAX_VARS];
    uint32_t var_cnt;
    uint32_t eval_errors;
} JqEnv;

static JqVal make_null(void) {
    JqVal v;
    v.kind = JV_NULL;
    return v;
}

static JqVal make_bool(bool b) {
    JqVal v;
    v.kind = JV_BOOL;
    v.u.b = b;
    return v;
}

static JqVal make_num(double d) {
    JqVal v;
    v.kind = JV_NUM;
    v.u.num = d;
    return v;
}

static JqVal make_str(const char *s, uint32_t len) {
    JqVal v;
    v.kind = JV_STR;
    v.u.str.ptr = s;
    v.u.str.len = len;
    return v;
}

JqVal jq_val_from_yyjson(yyjson_val *v) {
    if (!v) return make_null();
    switch (yyjson_get_type(v)) {
    case YYJSON_TYPE_NULL:
        return make_null();
    case YYJSON_TYPE_BOOL:
        return make_bool(yyjson_get_bool(v));
    case YYJSON_TYPE_NUM:
        return make_num(yyjson_get_num(v));
    case YYJSON_TYPE_STR: {
        const char *s = yyjson_get_str(v);
        uint32_t l = (uint32_t)yyjson_get_len(v);
        return make_str(s, l);
    }
    case YYJSON_TYPE_ARR: {
        uint32_t n = (uint32_t)yyjson_arr_size(v);
        JqVal out;
        out.kind = JV_ARR;
        out.u.arr.count = n;
        out.u.arr.items = n ? (JqVal *)glorp_malloc(n * sizeof(JqVal)) : NULL;
        size_t idx, max;
        yyjson_val *item;
        yyjson_arr_foreach(v, idx, max, item) {
            out.u.arr.items[idx] = jq_val_from_yyjson(item);
        }
        return out;
    }
    case YYJSON_TYPE_OBJ: {
        uint32_t n = (uint32_t)yyjson_obj_size(v);
        JqVal out;
        out.kind = JV_OBJ;
        out.u.obj.count = n;
        out.u.obj.keys = n ? (const char **)glorp_malloc(n * sizeof(char *)) : NULL;
        out.u.obj.klens = n ? (uint32_t *)glorp_malloc(n * sizeof(uint32_t)) : NULL;
        out.u.obj.vals = n ? (JqVal *)glorp_malloc(n * sizeof(JqVal)) : NULL;
        size_t idx, max;
        yyjson_val *key, *val;
        yyjson_obj_foreach(v, idx, max, key, val) {
            out.u.obj.keys[idx] = yyjson_get_str(key);
            out.u.obj.klens[idx] = (uint32_t)yyjson_get_len(key);
            out.u.obj.vals[idx] = jq_val_from_yyjson(val);
        }
        return out;
    }
    default:
        return make_null();
    }
}

static bool jq_truthy(JqVal v) {
    if (v.kind == JV_NULL) return false;
    if (v.kind == JV_BOOL) return v.u.b;
    return true;
}

static void list_push(JqValList *out, JqVal v) {
    if (out->count < JQ_MAX_RESULTS) {
        out->items[out->count++] = v;
    }
}

static JqVal obj_lookup(JqVal obj, const char *k, uint32_t klen) {
    if (obj.kind == JV_NULL) return make_null();
    if (obj.kind != JV_OBJ) return make_null();
    for (uint32_t i = 0; i < obj.u.obj.count; i++) {
        if (obj.u.obj.klens[i] == klen && memcmp(obj.u.obj.keys[i], k, klen) == 0) {
            return obj.u.obj.vals[i];
        }
    }
    return make_null();
}

static bool obj_has(JqVal obj, const char *k, uint32_t klen) {
    if (obj.kind != JV_OBJ) return false;
    for (uint32_t i = 0; i < obj.u.obj.count; i++) {
        if (obj.u.obj.klens[i] == klen && memcmp(obj.u.obj.keys[i], k, klen) == 0) {
            return true;
        }
    }
    return false;
}

static void eval_recurse(JqVal v, JqValList *out) {
    list_push(out, v);
    if (v.kind == JV_ARR) {
        for (uint32_t i = 0; i < v.u.arr.count; i++) {
            eval_recurse(v.u.arr.items[i], out);
        }
    } else if (v.kind == JV_OBJ) {
        for (uint32_t i = 0; i < v.u.obj.count; i++) {
            eval_recurse(v.u.obj.vals[i], out);
        }
    }
}

static bool eval_node(JqEnv *env, int32_t nid, JqVal input, JqValList *out);

static JqValList *alloc_list(void) {
    JqValList *l = (JqValList *)glorp_malloc(sizeof(JqValList));
    l->count = 0;
    return l;
}

static bool eval_binop(JqEnv *env, const JqNode *nd, JqVal input, JqValList *out) {
    // Allocate temporary lists from resettable arena to avoid deep recursion stack blowup
    JqValList *lvals = alloc_list();
    JqValList *rvals = alloc_list();
    eval_node(env, nd->left, input, lvals);
    if (nd->op == JT_ALT) {
        bool any = false;
        for (uint32_t i = 0; i < lvals->count; i++) {
            if (jq_truthy(lvals->items[i])) {
                list_push(out, lvals->items[i]);
                any = true;
            }
        }
        if (any) return true;
        eval_node(env, nd->right, input, out);
        return true;
    }
    eval_node(env, nd->right, input, rvals);
    for (uint32_t i = 0; i < lvals->count; i++) {
        for (uint32_t j = 0; j < rvals->count; j++) {
            JqVal a = lvals->items[i];
            JqVal b = rvals->items[j];
            switch (nd->op) {
            case JT_KW_AND:
                list_push(out, make_bool(jq_truthy(a) && jq_truthy(b)));
                break;
            case JT_KW_OR:
                list_push(out, make_bool(jq_truthy(a) || jq_truthy(b)));
                break;
            case JT_PLUS:
                if (a.kind == JV_NUM && b.kind == JV_NUM) {
                    list_push(out, make_num(a.u.num + b.u.num));
                } else if (a.kind == JV_STR && b.kind == JV_STR) {
                    uint32_t nl = a.u.str.len + b.u.str.len;
                    char *buf = (char *)glorp_malloc(nl + 1);
                    memcpy(buf, a.u.str.ptr, a.u.str.len);
                    memcpy(buf + a.u.str.len, b.u.str.ptr, b.u.str.len);
                    buf[nl] = '\0';
                    list_push(out, make_str(buf, nl));
                } else {
                    list_push(out, make_null());
                }
                break;
            case JT_MINUS:
                list_push(out, (a.kind == JV_NUM && b.kind == JV_NUM) ? make_num(a.u.num - b.u.num) : make_null());
                break;
            case JT_STAR:
                list_push(out, (a.kind == JV_NUM && b.kind == JV_NUM) ? make_num(a.u.num * b.u.num) : make_null());
                break;
            case JT_SLASH:
                list_push(out, (a.kind == JV_NUM && b.kind == JV_NUM && b.u.num != 0.0) ? make_num(a.u.num / b.u.num) : make_null());
                break;
            case JT_EQ:
                if (a.kind != b.kind) list_push(out, make_bool(false));
                else if (a.kind == JV_NUM) list_push(out, make_bool(a.u.num == b.u.num));
                else if (a.kind == JV_BOOL) list_push(out, make_bool(a.u.b == b.u.b));
                else if (a.kind == JV_STR) list_push(out, make_bool(a.u.str.len == b.u.str.len && memcmp(a.u.str.ptr, b.u.str.ptr, a.u.str.len) == 0));
                else list_push(out, make_bool(a.kind == JV_NULL));
                break;
            case JT_NE:
                if (a.kind != b.kind) list_push(out, make_bool(true));
                else if (a.kind == JV_NUM) list_push(out, make_bool(a.u.num != b.u.num));
                else if (a.kind == JV_BOOL) list_push(out, make_bool(a.u.b != b.u.b));
                else if (a.kind == JV_STR) list_push(out, make_bool(a.u.str.len != b.u.str.len || memcmp(a.u.str.ptr, b.u.str.ptr, a.u.str.len) != 0));
                else list_push(out, make_bool(false));
                break;
            case JT_LT:
                list_push(out, make_bool(a.kind == JV_NUM && b.kind == JV_NUM && a.u.num < b.u.num));
                break;
            case JT_LE:
                list_push(out, make_bool(a.kind == JV_NUM && b.kind == JV_NUM && a.u.num <= b.u.num));
                break;
            case JT_GT:
                list_push(out, make_bool(a.kind == JV_NUM && b.kind == JV_NUM && a.u.num > b.u.num));
                break;
            case JT_GE:
                list_push(out, make_bool(a.kind == JV_NUM && b.kind == JV_NUM && a.u.num >= b.u.num));
                break;
            default:
                list_push(out, make_null());
                break;
            }
        }
    }
    return true;
}

static bool node_name_eq(const JqParser *p, const JqNode *nd, const char *lit) {
    size_t l = strlen(lit);
    return nd->str_len == l && memcmp(p->str_pool + nd->str_off, lit, l) == 0;
}

static bool eval_node(JqEnv *env, int32_t nid, JqVal input, JqValList *out) {
    if (nid < 0 || (uint32_t)nid >= env->p->node_cnt) return true;
    const JqNode *nd = &env->p->nodes[nid];

    switch (nd->kind) {
    case JN_IDENTITY:
        list_push(out, input);
        return true;

    case JN_RECURSE:
        eval_recurse(input, out);
        return true;

    case JN_FIELD: {
        const char *fname = env->p->str_pool + nd->str_off;
        if (nd->left < 0) {
            if (input.kind != JV_OBJ && input.kind != JV_NULL) {
                env->eval_errors++;
                return false;
            }
            list_push(out, obj_lookup(input, fname, nd->str_len));
            return true;
        }
        JqValList base = {0};
        if (!eval_node(env, nd->left, input, &base)) return false;
        for (uint32_t i = 0; i < base.count; i++) {
            if (base.items[i].kind != JV_OBJ && base.items[i].kind != JV_NULL) {
                env->eval_errors++;
                return false;
            }
            list_push(out, obj_lookup(base.items[i], fname, nd->str_len));
        }
        return true;
    }

    case JN_ITER: {
        JqValList base = {0};
        if (nd->left < 0) {
            list_push(&base, input);
        } else if (!eval_node(env, nd->left, input, &base)) {
            return false;
        }
        for (uint32_t i = 0; i < base.count; i++) {
            JqVal v = base.items[i];
            if (v.kind == JV_ARR) {
                for (uint32_t k = 0; k < v.u.arr.count; k++) list_push(out, v.u.arr.items[k]);
            } else if (v.kind == JV_OBJ) {
                for (uint32_t k = 0; k < v.u.obj.count; k++) list_push(out, v.u.obj.vals[k]);
            } else {
                env->eval_errors++;
                return false;
            }
        }
        return true;
    }

    case JN_INDEX: {
        JqValList base = {0}, idx = {0};
        if (nd->left < 0) list_push(&base, input);
        else if (!eval_node(env, nd->left, input, &base)) return false;
        if (!eval_node(env, nd->right, input, &idx)) return false;
        for (uint32_t i = 0; i < base.count; i++) {
            for (uint32_t j = 0; j < idx.count; j++) {
                JqVal b = base.items[i], k = idx.items[j];
                if (b.kind == JV_ARR && k.kind == JV_NUM) {
                    int32_t ix = (int32_t)k.u.num;
                    if (ix < 0) ix += (int32_t)b.u.arr.count;
                    if (ix >= 0 && (uint32_t)ix < b.u.arr.count) list_push(out, b.u.arr.items[ix]);
                    else list_push(out, make_null());
                } else if (b.kind == JV_OBJ && k.kind == JV_STR) {
                    list_push(out, obj_lookup(b, k.u.str.ptr, k.u.str.len));
                } else {
                    list_push(out, make_null());
                }
            }
        }
        return true;
    }

    case JN_SLICE: {
        JqValList base = {0}, sa = {0}, sb = {0};
        if (nd->left < 0) list_push(&base, input);
        else eval_node(env, nd->left, input, &base);
        if (nd->right >= 0) eval_node(env, nd->right, input, &sa);
        if (nd->third >= 0) eval_node(env, nd->third, input, &sb);
        int32_t a = (sa.count > 0 && sa.items[0].kind == JV_NUM) ? (int32_t)sa.items[0].u.num : 0;
        for (uint32_t i = 0; i < base.count; i++) {
            JqVal v = base.items[i];
            if (v.kind == JV_ARR) {
                int32_t n = (int32_t)v.u.arr.count;
                int32_t b = (sb.count > 0 && sb.items[0].kind == JV_NUM) ? (int32_t)sb.items[0].u.num : n;
                if (a < 0) a += n;
                if (b < 0) b += n;
                if (a < 0) a = 0;
                if (b > n) b = n;
                uint32_t cnt = (b > a) ? (uint32_t)(b - a) : 0;
                JqVal res;
                res.kind = JV_ARR;
                res.u.arr.count = cnt;
                res.u.arr.items = cnt ? (JqVal *)glorp_malloc(cnt * sizeof(JqVal)) : NULL;
                if (cnt) memcpy(res.u.arr.items, v.u.arr.items + a, cnt * sizeof(JqVal));
                list_push(out, res);
            } else {
                list_push(out, make_null());
            }
        }
        return true;
    }

    case JN_OPT: {
        uint32_t saved_err = env->eval_errors;
        JqValList tmp = {0};
        if (eval_node(env, nd->left, input, &tmp)) {
            for (uint32_t i = 0; i < tmp.count; i++) list_push(out, tmp.items[i]);
        } else {
            env->eval_errors = saved_err;
        }
        return true;
    }

    case JN_TRY: {
        uint32_t saved_err = env->eval_errors;
        JqValList tmp = {0};
        if (eval_node(env, nd->left, input, &tmp)) {
            for (uint32_t i = 0; i < tmp.count; i++) list_push(out, tmp.items[i]);
        } else {
            env->eval_errors = saved_err;
            if (nd->right >= 0) {
                eval_node(env, nd->right, make_str("error", 5), out);
            }
        }
        return true;
    }

    case JN_PIPE: {
        JqValList mid = {0};
        if (!eval_node(env, nd->left, input, &mid)) return false;
        for (uint32_t i = 0; i < mid.count; i++) {
            if (!eval_node(env, nd->right, mid.items[i], out)) return false;
        }
        return true;
    }

    case JN_COMMA: {
        if (!eval_node(env, nd->left, input, out)) return false;
        return eval_node(env, nd->right, input, out);
    }

    case JN_AS: {
        JqValList bound = {0};
        if (!eval_node(env, nd->left, input, &bound)) return false;
        const char *vname = env->p->str_pool + nd->str_off;
        for (uint32_t i = 0; i < bound.count; i++) {
            if (env->var_cnt < MAX_VARS) {
                env->vars[env->var_cnt++] = (JqVarBind){ vname, nd->str_len, bound.items[i] };
                eval_node(env, nd->right, input, out);
                env->var_cnt--;
            }
        }
        return true;
    }

    case JN_VAR: {
        const char *vname = env->p->str_pool + nd->str_off;
        for (int32_t i = (int32_t)env->var_cnt - 1; i >= 0; i--) {
            if (env->vars[i].len == nd->str_len && memcmp(env->vars[i].name, vname, nd->str_len) == 0) {
                list_push(out, env->vars[i].val);
                return true;
            }
        }
        list_push(out, make_null());
        return true;
    }

    case JN_LITERAL:
        if (nd->lit_kind == JLIT_NULL) list_push(out, make_null());
        else if (nd->lit_kind == JLIT_BOOL) list_push(out, make_bool(nd->num_val != 0.0));
        else if (nd->lit_kind == JLIT_NUM) list_push(out, make_num(nd->num_val));
        else list_push(out, make_str(env->p->str_pool + nd->str_off, nd->str_len));
        return true;

    case JN_ARRAY: {
        JqValList elems = {0};
        if (nd->left >= 0) {
            if (!eval_node(env, nd->left, input, &elems)) return false;
        }
        JqVal arr;
        arr.kind = JV_ARR;
        arr.u.arr.count = elems.count;
        arr.u.arr.items = elems.count ? (JqVal *)glorp_malloc(elems.count * sizeof(JqVal)) : NULL;
        if (elems.count) memcpy(arr.u.arr.items, elems.items, elems.count * sizeof(JqVal));
        list_push(out, arr);
        return true;
    }

    case JN_OBJECT: {
        uint32_t ec = nd->entry_cnt;
        JqVal obj;
        obj.kind = JV_OBJ;
        obj.u.obj.count = ec;
        obj.u.obj.keys = ec ? (const char **)glorp_malloc(ec * sizeof(char *)) : NULL;
        obj.u.obj.klens = ec ? (uint32_t *)glorp_malloc(ec * sizeof(uint32_t)) : NULL;
        obj.u.obj.vals = ec ? (JqVal *)glorp_malloc(ec * sizeof(JqVal)) : NULL;

        for (uint32_t i = 0; i < ec; i++) {
            const JqObjEntry *e = &env->p->entries[nd->entry_off + i];
            if (e->key_node >= 0) {
                JqValList kv = {0};
                eval_node(env, e->key_node, input, &kv);
                if (kv.count > 0 && kv.items[0].kind == JV_STR) {
                    obj.u.obj.keys[i] = kv.items[0].u.str.ptr;
                    obj.u.obj.klens[i] = kv.items[0].u.str.len;
                } else {
                    obj.u.obj.keys[i] = "_dyn";
                    obj.u.obj.klens[i] = 4;
                }
            } else {
                obj.u.obj.keys[i] = env->p->str_pool + e->key_off;
                obj.u.obj.klens[i] = e->key_len;
            }
            if (e->is_shorthand) {
                obj.u.obj.vals[i] = obj_lookup(input, obj.u.obj.keys[i], obj.u.obj.klens[i]);
            } else {
                JqValList vv = {0};
                eval_node(env, e->val_node, input, &vv);
                obj.u.obj.vals[i] = vv.count > 0 ? vv.items[0] : make_null();
            }
        }
        list_push(out, obj);
        return true;
    }

    case JN_IF: {
        JqValList cond = {0};
        eval_node(env, nd->left, input, &cond);
        for (uint32_t i = 0; i < cond.count; i++) {
            if (jq_truthy(cond.items[i])) {
                eval_node(env, nd->right, input, out);
            } else if (nd->third >= 0) {
                eval_node(env, nd->third, input, out);
            } else {
                list_push(out, input);
            }
        }
        return true;
    }

    case JN_BINOP:
        return eval_binop(env, nd, input, out);

    case JN_UNOP: {
        JqValList inner = {0};
        eval_node(env, nd->left, input, &inner);
        for (uint32_t i = 0; i < inner.count; i++) {
            if (nd->op == JT_MINUS && inner.items[i].kind == JV_NUM) {
                list_push(out, make_num(-inner.items[i].u.num));
            } else if (nd->op == JT_KW_NOT) {
                list_push(out, make_bool(!jq_truthy(inner.items[i])));
            } else {
                list_push(out, make_null());
            }
        }
        return true;
    }

    case JN_CALL: {
        if (node_name_eq(env->p, nd, "empty")) {
            return true;
        } else if (node_name_eq(env->p, nd, "select")) {
            JqValList cond = {0};
            eval_node(env, nd->left, input, &cond);
            for (uint32_t i = 0; i < cond.count; i++) {
                if (jq_truthy(cond.items[i])) {
                    list_push(out, input);
                    break;
                }
            }
            return true;
        } else if (node_name_eq(env->p, nd, "map")) {
            if (input.kind != JV_ARR) { env->eval_errors++; return false; }
            JqValList mapped = {0};
            for (uint32_t i = 0; i < input.u.arr.count; i++) {
                eval_node(env, nd->left, input.u.arr.items[i], &mapped);
            }
            JqVal arr;
            arr.kind = JV_ARR;
            arr.u.arr.count = mapped.count;
            arr.u.arr.items = mapped.count ? (JqVal *)glorp_malloc(mapped.count * sizeof(JqVal)) : NULL;
            if (mapped.count) memcpy(arr.u.arr.items, mapped.items, mapped.count * sizeof(JqVal));
            list_push(out, arr);
            return true;
        } else if (node_name_eq(env->p, nd, "length")) {
            if (input.kind == JV_ARR) list_push(out, make_num((double)input.u.arr.count));
            else if (input.kind == JV_OBJ) list_push(out, make_num((double)input.u.obj.count));
            else if (input.kind == JV_STR) list_push(out, make_num((double)input.u.str.len));
            else if (input.kind == JV_NULL) list_push(out, make_num(0.0));
            else list_push(out, make_null());
            return true;
        } else if (node_name_eq(env->p, nd, "keys")) {
            if (input.kind == JV_OBJ) {
                uint32_t cnt = input.u.obj.count;
                JqVal arr;
                arr.kind = JV_ARR;
                arr.u.arr.count = cnt;
                arr.u.arr.items = cnt ? (JqVal *)glorp_malloc(cnt * sizeof(JqVal)) : NULL;
                for (uint32_t i = 0; i < cnt; i++) {
                    arr.u.arr.items[i] = make_str(input.u.obj.keys[i], input.u.obj.klens[i]);
                }
                list_push(out, arr);
            } else {
                list_push(out, make_null());
            }
            return true;
        } else if (node_name_eq(env->p, nd, "objects")) {
            if (input.kind == JV_OBJ) list_push(out, input);
            return true;
        } else if (node_name_eq(env->p, nd, "arrays")) {
            if (input.kind == JV_ARR) list_push(out, input);
            return true;
        } else if (node_name_eq(env->p, nd, "numbers")) {
            if (input.kind == JV_NUM) list_push(out, input);
            return true;
        } else if (node_name_eq(env->p, nd, "strings")) {
            if (input.kind == JV_STR) list_push(out, input);
            return true;
        } else if (node_name_eq(env->p, nd, "has")) {
            JqValList key = {0};
            eval_node(env, nd->left, input, &key);
            bool found = false;
            if (key.count > 0 && key.items[0].kind == JV_STR) {
                found = obj_has(input, key.items[0].u.str.ptr, key.items[0].u.str.len);
            }
            list_push(out, make_bool(found));
            return true;
        } else if (node_name_eq(env->p, nd, "type")) {
            const char *ts = "null";
            if (input.kind == JV_BOOL) ts = "boolean";
            else if (input.kind == JV_NUM) ts = "number";
            else if (input.kind == JV_STR) ts = "string";
            else if (input.kind == JV_ARR) ts = "array";
            else if (input.kind == JV_OBJ) ts = "object";
            list_push(out, make_str(ts, (uint32_t)strlen(ts)));
            return true;
        } else if (node_name_eq(env->p, nd, "tonumber")) {
            if (input.kind == JV_NUM) { list_push(out, input); return true; }
            if (input.kind == JV_STR && input.u.str.len > 0) {
                double v = 0.0;
                for (uint32_t i = 0; i < input.u.str.len; i++) {
                    char c = input.u.str.ptr[i];
                    if (c < '0' || c > '9') { env->eval_errors++; return false; }
                    v = v * 10.0 + (double)(c - '0');
                }
                list_push(out, make_num(v));
                return true;
            }
            env->eval_errors++;
            return false;
        } else if (node_name_eq(env->p, nd, "ascii_upcase")) {
            if (input.kind != JV_STR) { env->eval_errors++; return false; }
            char *buf = (char *)glorp_malloc(input.u.str.len + 1);
            for (uint32_t i = 0; i < input.u.str.len; i++) {
                char c = input.u.str.ptr[i];
                buf[i] = (c >= 'a' && c <= 'z') ? (char)(c - 32) : c;
            }
            buf[input.u.str.len] = '\0';
            list_push(out, make_str(buf, input.u.str.len));
            return true;
        }
        list_push(out, input);
        return true;
    }

    default:
        return true;
    }
}

static uint64_t hash_val(uint64_t h, JqVal v) {
    h = XXH64(&v.kind, sizeof(v.kind), h);
    switch (v.kind) {
    case JV_BOOL: {
        uint8_t b = v.u.b ? 1 : 0;
        return XXH64(&b, 1, h);
    }
    case JV_NUM: {
        int64_t q = (int64_t)(v.u.num * 1000.0);
        return XXH64(&q, sizeof(q), h);
    }
    case JV_STR:
        return XXH64(v.u.str.ptr, v.u.str.len, h);
    case JV_ARR:
        for (uint32_t i = 0; i < v.u.arr.count; i++) {
            h = hash_val(h, v.u.arr.items[i]);
        }
        return h;
    case JV_OBJ:
        for (uint32_t i = 0; i < v.u.obj.count; i++) {
            h = XXH64(v.u.obj.keys[i], v.u.obj.klens[i], h);
            h = hash_val(h, v.u.obj.vals[i]);
        }
        return h;
    default:
        return h;
    }
}

uint64_t jq_eval_and_hash(const JqParser *p, int32_t root_node, JqVal input, uint64_t seed) {
    JqEnv env = {0};
    env.p = p;
    JqValList out = {0};
    eval_node(&env, root_node, input, &out);

    uint64_t h = seed;
    h = XXH64(&p->node_cnt, sizeof(p->node_cnt), h);
    h = XXH64(&p->errors, sizeof(p->errors), h);
    h = XXH64(&out.count, sizeof(out.count), h);
    for (uint32_t i = 0; i < out.count; i++) {
        h = hash_val(h, out.items[i]);
    }
    return h;
}
