#include "effects.h"
#include "glorp_shim.h"
#include "cJSON.h"
#include <ctype.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    const char *p;
    const char *err;
} Parser;

static Expr *alloc_expr(ExprKind kind) {
    Expr *e = (Expr *)glorp_calloc(1, sizeof(Expr));
    if (e) e->kind = kind;
    return e;
}

static void skip_ws(Parser *ps) {
    while (*ps->p) {
        if (*ps->p == ' ' || *ps->p == '\t' || *ps->p == '\n' || *ps->p == '\r') {
            ps->p++;
        } else if (ps->p[0] == '-' && ps->p[1] == '-') {
            while (*ps->p && *ps->p != '\n') ps->p++;
        } else {
            break;
        }
    }
}

static int starts_kw(Parser *ps, const char *kw) {
    skip_ws(ps);
    size_t len = strlen(kw);
    if (strncmp(ps->p, kw, len) == 0 && !isalnum((unsigned char)ps->p[len]) && ps->p[len] != '_') {
        ps->p += len;
        return 1;
    }
    return 0;
}

static int match_ch(Parser *ps, char c) {
    skip_ws(ps);
    if (*ps->p == c) {
        ps->p++;
        return 1;
    }
    return 0;
}

static int match_str(Parser *ps, const char *s) {
    skip_ws(ps);
    size_t len = strlen(s);
    if (strncmp(ps->p, s, len) == 0) {
        ps->p += len;
        return 1;
    }
    return 0;
}

static int parse_ident(Parser *ps, char *out, size_t cap) {
    skip_ws(ps);
    if (!isalpha((unsigned char)*ps->p) && *ps->p != '_') return 0;
    size_t n = 0;
    while (isalnum((unsigned char)*ps->p) || *ps->p == '_') {
        if (n + 1 < cap) out[n++] = *ps->p;
        ps->p++;
    }
    out[n] = '\0';
    return 1;
}

static int map_eff_name(const char *s) {
    if (strcmp(s, "IO") == 0) return EFF_IO;
    if (strcmp(s, "State") == 0) return EFF_STATE;
    if (strcmp(s, "Exn") == 0) return EFF_EXN;
    if (strcmp(s, "Reader") == 0) return EFF_READER;
    if (strcmp(s, "Yield") == 0) return EFF_YIELD;
    if (strcmp(s, "Async") == 0) return EFF_ASYNC;
    if (strcmp(s, "Trace") == 0) return EFF_TRACE;
    if (strcmp(s, "Choice") == 0) return EFF_CHOICE;
    return 0;
}

static int map_op_name(const char *s) {
    if (strcmp(s, "get") == 0 || strcmp(s, "print") == 0 || strcmp(s, "raise") == 0 ||
        strcmp(s, "ask") == 0 || strcmp(s, "emit") == 0 || strcmp(s, "await") == 0 ||
        strcmp(s, "log") == 0 || strcmp(s, "flip") == 0) return 0;
    if (strcmp(s, "put") == 0 || strcmp(s, "read") == 0 || strcmp(s, "fail") == 0 ||
        strcmp(s, "local") == 0 || strcmp(s, "fork") == 0 || strcmp(s, "choose") == 0) return 1;
    return 0;
}

static Expr *parse_seq(Parser *ps);

static Expr *parse_atom(Parser *ps) {
    skip_ws(ps);
    if (ps->err) return NULL;

    if (match_str(ps, "()")) {
        return alloc_expr(EXPR_LIT_UNIT);
    }
    if (starts_kw(ps, "true")) {
        Expr *e = alloc_expr(EXPR_LIT_BOOL);
        e->u.bool_val = 1;
        return e;
    }
    if (starts_kw(ps, "false")) {
        Expr *e = alloc_expr(EXPR_LIT_BOOL);
        e->u.bool_val = 0;
        return e;
    }
    if (*ps->p == '"') {
        ps->p++;
        while (*ps->p && *ps->p != '"') ps->p++;
        if (*ps->p == '"') ps->p++;
        return alloc_expr(EXPR_LIT_STR);
    }
    if (isdigit((unsigned char)*ps->p)) {
        int32_t v = 0;
        while (isdigit((unsigned char)*ps->p)) {
            v = v * 10 + (*ps->p - '0');
            ps->p++;
        }
        Expr *e = alloc_expr(EXPR_LIT_INT);
        e->u.int_val = v;
        return e;
    }
    if (match_ch(ps, '(')) {
        Expr *inner = parse_seq(ps);
        if (!match_ch(ps, ')')) ps->err = "expected ')'";
        return inner;
    }
    if (starts_kw(ps, "perform")) {
        char eff[16], op[16];
        if (!parse_ident(ps, eff, sizeof(eff))) { ps->err = "expected effect"; return NULL; }
        if (!match_ch(ps, '.')) { ps->err = "expected '.'"; return NULL; }
        if (!parse_ident(ps, op, sizeof(op))) { ps->err = "expected op"; return NULL; }
        if (!match_ch(ps, '(')) { ps->err = "expected '('"; return NULL; }
        Expr *arg = parse_seq(ps);
        if (!match_ch(ps, ')')) { ps->err = "expected ')'"; return NULL; }
        Expr *e = alloc_expr(EXPR_PERFORM);
        e->u.perform.eff_label = map_eff_name(eff);
        e->u.perform.op_id = map_op_name(op);
        e->u.perform.arg = arg;
        return e;
    }
    if (starts_kw(ps, "fn")) {
        char param[16];
        if (!parse_ident(ps, param, sizeof(param))) { ps->err = "expected param"; return NULL; }
        if (!match_str(ps, "->")) { ps->err = "expected '->'"; return NULL; }
        Expr *body = parse_seq(ps);
        Expr *e = alloc_expr(EXPR_LAM);
        strcpy(e->u.lam.param, param);
        e->u.lam.body = body;
        return e;
    }
    if (starts_kw(ps, "let")) {
        char name[16];
        if (!parse_ident(ps, name, sizeof(name))) { ps->err = "expected let name"; return NULL; }
        if (!match_ch(ps, '=')) { ps->err = "expected '='"; return NULL; }
        Expr *rhs = parse_seq(ps);
        if (!starts_kw(ps, "in")) { ps->err = "expected 'in'"; return NULL; }
        Expr *body = parse_seq(ps);
        Expr *e = alloc_expr(EXPR_LET);
        strcpy(e->u.let.name, name);
        e->u.let.rhs = rhs;
        e->u.let.body = body;
        return e;
    }
    if (starts_kw(ps, "if")) {
        Expr *c = parse_seq(ps);
        if (!starts_kw(ps, "then")) { ps->err = "expected 'then'"; return NULL; }
        Expr *t = parse_seq(ps);
        if (!starts_kw(ps, "else")) { ps->err = "expected 'else'"; return NULL; }
        Expr *f = parse_seq(ps);
        Expr *e = alloc_expr(EXPR_IF);
        e->u.if_expr.cond = c;
        e->u.if_expr.then_br = t;
        e->u.if_expr.else_br = f;
        return e;
    }
    if (starts_kw(ps, "handle")) {
        if (!match_ch(ps, '{')) { ps->err = "expected '{'"; return NULL; }
        Expr *body = parse_seq(ps);
        if (!match_ch(ps, '}')) { ps->err = "expected '}'"; return NULL; }
        if (!starts_kw(ps, "with")) { ps->err = "expected 'with'"; return NULL; }
        if (!match_ch(ps, '{')) { ps->err = "expected '{'"; return NULL; }

        Expr *e = alloc_expr(EXPR_HANDLE);
        e->u.handle.body = body;
        strcpy(e->u.handle.ret_name, "_");
        e->u.handle.ret_body = NULL;

        while (!match_ch(ps, '}') && *ps->p && !ps->err) {
            if (starts_kw(ps, "return")) {
                if (!parse_ident(ps, e->u.handle.ret_name, sizeof(e->u.handle.ret_name))) {
                    ps->err = "expected ret var";
                    break;
                }
                if (!match_str(ps, "->")) { ps->err = "expected '->'"; break; }
                e->u.handle.ret_body = parse_seq(ps);
            } else {
                char eff[16], op[16];
                if (!parse_ident(ps, eff, sizeof(eff))) { ps->err = "expected clause eff"; break; }
                if (!match_ch(ps, '.')) { ps->err = "expected '.'"; break; }
                if (!parse_ident(ps, op, sizeof(op))) { ps->err = "expected clause op"; break; }
                if (!match_ch(ps, '(')) { ps->err = "expected '('"; break; }
                char argn[16], kn[16];
                if (!parse_ident(ps, argn, sizeof(argn))) { ps->err = "expected arg"; break; }
                if (!match_ch(ps, ',')) { ps->err = "expected ','"; break; }
                if (!parse_ident(ps, kn, sizeof(kn))) { ps->err = "expected k"; break; }
                if (!match_ch(ps, ')')) { ps->err = "expected ')'"; break; }
                if (!match_str(ps, "->")) { ps->err = "expected '->'"; break; }
                Expr *cb = parse_seq(ps);
                if (e->u.handle.num_clauses < 4) {
                    HandlerClause *hc = &e->u.handle.clauses[e->u.handle.num_clauses++];
                    hc->eff_label = map_eff_name(eff);
                    hc->op_id = map_op_name(op);
                    strcpy(hc->arg_name, argn);
                    strcpy(hc->k_name, kn);
                    hc->body = cb;
                }
            }
            match_ch(ps, '|');
        }
        return e;
    }

    char ident[16];
    if (parse_ident(ps, ident, sizeof(ident))) {
        Expr *e = alloc_expr(EXPR_VAR);
        strcpy(e->u.name, ident);
        return e;
    }
    ps->err = "unexpected token";
    return NULL;
}

static Expr *parse_app(Parser *ps) {
    Expr *fn = parse_atom(ps);
    while (!ps->err) {
        skip_ws(ps);
        if (*ps->p == '\0' || *ps->p == ')' || *ps->p == '}' || *ps->p == ';' ||
            *ps->p == '|' || *ps->p == ',' || *ps->p == '+' || *ps->p == '-' ||
            *ps->p == '*' || *ps->p == '=') break;
        if (strncmp(ps->p, "in", 2) == 0 && !isalnum((unsigned char)ps->p[2])) break;
        if (strncmp(ps->p, "then", 4) == 0 && !isalnum((unsigned char)ps->p[4])) break;
        if (strncmp(ps->p, "else", 4) == 0 && !isalnum((unsigned char)ps->p[4])) break;
        if (strncmp(ps->p, "with", 4) == 0 && !isalnum((unsigned char)ps->p[4])) break;
        if (strncmp(ps->p, "->", 2) == 0) break;
        Expr *arg = parse_atom(ps);
        if (!arg) break;
        Expr *app = alloc_expr(EXPR_APP);
        app->u.app.fn = fn;
        app->u.app.arg = arg;
        fn = app;
    }
    return fn;
}

static Expr *parse_binop(Parser *ps) {
    Expr *lhs = parse_app(ps);
    while (!ps->err) {
        skip_ws(ps);
        if (*ps->p == '+' || (*ps->p == '-' && ps->p[1] != '>') || *ps->p == '*' ||
            (ps->p[0] == '=' && ps->p[1] == '=')) {
            int op = *ps->p;
            if (op == '=') ps->p += 2; else ps->p++;
            Expr *rhs = parse_app(ps);
            Expr *b = alloc_expr(EXPR_BINOP);
            b->u.binop.op = op;
            b->u.binop.lhs = lhs;
            b->u.binop.rhs = rhs;
            lhs = b;
        } else {
            break;
        }
    }
    return lhs;
}

static Expr *parse_seq(Parser *ps) {
    Expr *first = parse_binop(ps);
    while (!ps->err && match_ch(ps, ';')) {
        skip_ws(ps);
        if (*ps->p == '}' || *ps->p == ')' || *ps->p == '\0') break;
        Expr *sec = parse_binop(ps);
        Expr *s = alloc_expr(EXPR_SEQ);
        s->u.seq.first = first;
        s->u.seq.second = sec;
        first = s;
    }
    return first;
}

Expr *parse_effect_program(const char *src, const char **err_out) {
    Parser ps;
    ps.p = src;
    ps.err = NULL;
    Expr *root = parse_seq(&ps);
    if (err_out) *err_out = ps.err;
    return root;
}

static PrimType parse_prim_str(const char *s) {
    if (!s) return PRIM_UNIT;
    if (strcmp(s, "Int") == 0) return PRIM_INT;
    if (strcmp(s, "Bool") == 0) return PRIM_BOOL;
    if (strcmp(s, "Str") == 0) return PRIM_STR;
    return PRIM_UNIT;
}

int load_effect_registry_json(const char *json_str, EffRegistry *reg) {
    reg->num_ops = 0;
    cJSON *root = cJSON_Parse(json_str);
    if (!root || !cJSON_IsArray(root)) {
        if (root) cJSON_Delete(root);
        return 0;
    }
    int n = cJSON_GetArraySize(root);
    for (int i = 0; i < n && reg->num_ops < 24; i++) {
        cJSON *item = cJSON_GetArrayItem(root, i);
        cJSON *eff = cJSON_GetObjectItemCaseSensitive(item, "eff");
        cJSON *op = cJSON_GetObjectItemCaseSensitive(item, "op");
        cJSON *arg = cJSON_GetObjectItemCaseSensitive(item, "arg");
        cJSON *res = cJSON_GetObjectItemCaseSensitive(item, "res");
        cJSON *poly = cJSON_GetObjectItemCaseSensitive(item, "poly");
        if (!cJSON_IsString(eff) || !cJSON_IsString(op)) continue;
        EffOpSig *sig = &reg->ops[reg->num_ops++];
        sig->eff_label = map_eff_name(eff->valuestring);
        sig->op_id = map_op_name(op->valuestring);
        sig->arg_prim = parse_prim_str(cJSON_IsString(arg) ? arg->valuestring : "Unit");
        sig->res_prim = parse_prim_str(cJSON_IsString(res) ? res->valuestring : "Unit");
        sig->poly_state = cJSON_IsTrue(poly) ? 1 : 0;
    }
    cJSON_Delete(root);
    return reg->num_ops;
}
