#include "hoare.hpp"
#include "glorp_shim.h"
#include "yyjson.h"
#include <string.h>

static int32_t parse_var_id(const char *s) {
    if (!s || !*s) return 0;
    if (strcmp(s, "i") == 0) return 0;
    if (strcmp(s, "n") == 0) return 1;
    if (strcmp(s, "sum") == 0) return 2;
    if (strcmp(s, "x") == 0) return 3;
    if (strcmp(s, "y") == 0) return 4;
    if (strcmp(s, "k") == 0) return 5;
    return static_cast<int32_t>(s[0] & 31);
}

static int32_t parse_term_json(yyjson_val *v) {
    if (!v) return gc_term_const(0);
    if (yyjson_is_int(v)) return gc_term_const(static_cast<int32_t>(yyjson_get_sint(v)));
    if (yyjson_is_str(v)) return gc_term_var(parse_var_id(yyjson_get_str(v)));
    if (yyjson_is_obj(v)) {
        const char *op = yyjson_get_str(yyjson_obj_get(v, "op"));
        int32_t lhs = parse_term_json(yyjson_obj_get(v, "l"));
        int32_t rhs = parse_term_json(yyjson_obj_get(v, "r"));
        int32_t top = T_ADD;
        if (op && strcmp(op, "-") == 0) top = T_SUB;
        else if (op && strcmp(op, "*") == 0) top = T_MUL;
        return gc_term_bin(top, lhs, rhs);
    }
    return gc_term_const(0);
}

static int32_t parse_fol_json(yyjson_val *v) {
    if (!v) return gc_fol_bool(1);
    if (yyjson_is_bool(v)) return gc_fol_bool(yyjson_get_bool(v) ? 1 : 0);
    const char *kind = yyjson_get_str(yyjson_obj_get(v, "k"));
    if (!kind) return gc_fol_bool(1);

    if (strcmp(kind, "cmp") == 0) {
        const char *op = yyjson_get_str(yyjson_obj_get(v, "op"));
        int32_t cop = CMP_EQ;
        if (op) {
            if (strcmp(op, "!=") == 0) cop = CMP_NE;
            else if (strcmp(op, "<") == 0) cop = CMP_LT;
            else if (strcmp(op, "<=") == 0) cop = CMP_LE;
            else if (strcmp(op, ">") == 0) cop = CMP_GT;
            else if (strcmp(op, ">=") == 0) cop = CMP_GE;
        }
        return gc_fol_cmp(cop, parse_term_json(yyjson_obj_get(v, "l")), parse_term_json(yyjson_obj_get(v, "r")));
    }
    if (strcmp(kind, "not") == 0) {
        return gc_fol_not(parse_fol_json(yyjson_obj_get(v, "x")));
    }
    if (strcmp(kind, "and") == 0 || strcmp(kind, "or") == 0 || strcmp(kind, "imp") == 0 || strcmp(kind, "iff") == 0) {
        int32_t bop = FB_AND;
        if (strcmp(kind, "or") == 0) bop = FB_OR;
        else if (strcmp(kind, "imp") == 0) bop = FB_IMP;
        else if (strcmp(kind, "iff") == 0) bop = FB_IFF;
        return gc_fol_bin(bop, parse_fol_json(yyjson_obj_get(v, "l")), parse_fol_json(yyjson_obj_get(v, "r")));
    }
    if (strcmp(kind, "forall") == 0 || strcmp(kind, "exists") == 0) {
        int32_t is_fa = (strcmp(kind, "forall") == 0) ? 1 : 0;
        int32_t var = parse_var_id(yyjson_get_str(yyjson_obj_get(v, "var")));
        return gc_fol_quant(is_fa, var, parse_fol_json(yyjson_obj_get(v, "body")));
    }
    return gc_fol_bool(1);
}

static Stmt *parse_stmt_json(yyjson_val *v) {
    Stmt *s = static_cast<Stmt *>(glorp_calloc(1, sizeof(Stmt)));
    if (!v || !s) return s;
    const char *kind = yyjson_get_str(yyjson_obj_get(v, "s"));
    if (!kind || strcmp(kind, "skip") == 0) {
        s->kind = S_SKIP;
        return s;
    }
    if (strcmp(kind, "assign") == 0) {
        s->kind = S_ASSIGN;
        s->var_id = parse_var_id(yyjson_get_str(yyjson_obj_get(v, "var")));
        s->term_id = parse_term_json(yyjson_obj_get(v, "val"));
        return s;
    }
    if (strcmp(kind, "seq") == 0) {
        s->kind = S_SEQ;
        s->a = parse_stmt_json(yyjson_obj_get(v, "a"));
        s->b = parse_stmt_json(yyjson_obj_get(v, "b"));
        return s;
    }
    if (strcmp(kind, "if") == 0) {
        s->kind = S_IF;
        s->cond_fol = parse_fol_json(yyjson_obj_get(v, "cond"));
        s->a = parse_stmt_json(yyjson_obj_get(v, "then"));
        s->b = parse_stmt_json(yyjson_obj_get(v, "else"));
        return s;
    }
    if (strcmp(kind, "while") == 0) {
        s->kind = S_WHILE;
        s->cond_fol = parse_fol_json(yyjson_obj_get(v, "cond"));
        s->inv_fol = parse_fol_json(yyjson_obj_get(v, "inv"));
        s->a = parse_stmt_json(yyjson_obj_get(v, "body"));
        return s;
    }
    if (strcmp(kind, "assert") == 0) {
        s->kind = S_ASSERT;
        s->inv_fol = parse_fol_json(yyjson_obj_get(v, "cond"));
        return s;
    }
    return s;
}

int parse_hoare_suite_json(const char *json, size_t len, HoareProc *out_procs, int max_procs) {
    yyjson_doc *doc = yyjson_read(json, len, 0);
    if (!doc) return 0;
    yyjson_val *root = yyjson_doc_get_root(doc);
    int cnt = 0;
    size_t idx, max;
    yyjson_val *item;
    yyjson_arr_foreach(root, idx, max, item) {
        if (cnt >= max_procs) break;
        HoareProc *p = &out_procs[cnt++];
        p->pre_fol = parse_fol_json(yyjson_obj_get(item, "pre"));
        p->post_fol = parse_fol_json(yyjson_obj_get(item, "post"));
        p->body = parse_stmt_json(yyjson_obj_get(item, "body"));
    }
    yyjson_doc_free(doc);
    return cnt;
}
