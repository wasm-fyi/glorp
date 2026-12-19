#include "nbe.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

void term_arena_init(TermArena *a, uint32_t cap) {
    a->nodes = (FlatTerm *)glorp_malloc((size_t)cap * sizeof(FlatTerm));
    a->count = 0;
    a->cap = cap;
}

static int32_t arena_emit(TermArena *a, uint32_t tag, uint32_t d0, uint32_t d1) {
    if (a->count >= a->cap) return -1;
    uint32_t id = a->count++;
    a->nodes[id].tag = tag;
    a->nodes[id].data0 = d0;
    a->nodes[id].data1 = d1;
    a->nodes[id].pad = 0;
    return (int32_t)id;
}

typedef struct {
    const char *p;
    const char *names[128];
    uint32_t name_lens[128];
    uint32_t depth;
    TermArena *arena;
} Parser;

static void skip_ws(Parser *ps) {
    while (*ps->p == ' ' || *ps->p == '\t' || *ps->p == '\n' || *ps->p == '\r') {
        ps->p++;
    }
}

static int is_ident_char(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '\'';
}

static int starts_keyword(const char *p, const char *kw) {
    size_t len = strlen(kw);
    if (strncmp(p, kw, len) != 0) return 0;
    return !is_ident_char(p[len]);
}

static int32_t parse_expr(Parser *ps);

static int32_t parse_atom(Parser *ps) {
    skip_ws(ps);
    char c = *ps->p;
    if (c == '(') {
        ps->p++;
        int32_t e = parse_expr(ps);
        skip_ws(ps);
        if (*ps->p == ')') ps->p++;
        return e;
    }
    if (c == '\\' || starts_keyword(ps->p, "fun")) {
        if (c == '\\') ps->p++;
        else ps->p += 3;
        skip_ws(ps);
        uint32_t saved_depth = ps->depth;
        /* Support multi-binder `\x y z. body` */
        int binders = 0;
        while (*ps->p && *ps->p != '.' && *ps->p != '-') {
            skip_ws(ps);
            const char *start = ps->p;
            while (is_ident_char(*ps->p)) ps->p++;
            uint32_t len = (uint32_t)(ps->p - start);
            if (len == 0) break;
            if (ps->depth < 128) {
                ps->names[ps->depth] = start;
                ps->name_lens[ps->depth] = len;
                ps->depth++;
                binders++;
            }
            skip_ws(ps);
        }
        if (*ps->p == '.') ps->p++;
        else if (ps->p[0] == '-' && ps->p[1] == '>') ps->p += 2;
        int32_t body = parse_expr(ps);
        ps->depth = saved_depth;
        int32_t cur = body;
        for (int b = 0; b < binders; b++) {
            cur = arena_emit(ps->arena, TM_LAM, (uint32_t)cur, 0);
        }
        return cur;
    }
    if (starts_keyword(ps->p, "let")) {
        ps->p += 3;
        skip_ws(ps);
        const char *vname = ps->p;
        while (is_ident_char(*ps->p)) ps->p++;
        uint32_t vlen = (uint32_t)(ps->p - vname);
        skip_ws(ps);
        if (*ps->p == '=') ps->p++;
        int32_t val = parse_expr(ps);
        skip_ws(ps);
        if (starts_keyword(ps->p, "in")) ps->p += 2;
        uint32_t saved = ps->depth;
        if (ps->depth < 128) {
            ps->names[ps->depth] = vname;
            ps->name_lens[ps->depth] = vlen;
            ps->depth++;
        }
        int32_t body = parse_expr(ps);
        ps->depth = saved;
        int32_t lam = arena_emit(ps->arena, TM_LAM, (uint32_t)body, 0);
        return arena_emit(ps->arena, TM_APP, (uint32_t)lam, (uint32_t)val);
    }
    if (is_ident_char(c)) {
        const char *start = ps->p;
        while (is_ident_char(*ps->p)) ps->p++;
        uint32_t len = (uint32_t)(ps->p - start);
        if ((len == 2 && strncmp(start, "in", 2) == 0)) {
            ps->p = start;
            return -1;
        }
        for (int32_t i = (int32_t)ps->depth - 1; i >= 0; i--) {
            if (ps->name_lens[i] == len && strncmp(ps->names[i], start, len) == 0) {
                uint32_t db = (uint32_t)((int32_t)ps->depth - 1 - i);
                return arena_emit(ps->arena, TM_VAR, db, 0);
            }
        }
        return arena_emit(ps->arena, TM_VAR, 0, 0);
    }
    return -1;
}

static int32_t parse_expr(Parser *ps) {
    int32_t lhs = parse_atom(ps);
    if (lhs < 0) return -1;
    for (;;) {
        skip_ws(ps);
        char c = *ps->p;
        if (c == '\0' || c == ')' || c == '.' || starts_keyword(ps->p, "in")) break;
        int32_t rhs = parse_atom(ps);
        if (rhs < 0) break;
        lhs = arena_emit(ps->arena, TM_APP, (uint32_t)lhs, (uint32_t)rhs);
    }
    return lhs;
}

int32_t parse_lambda_term(TermArena *a, const char *src, const char *const *free_vars, uint32_t free_count) {
    Parser ps;
    memset(&ps, 0, sizeof(ps));
    ps.p = src;
    ps.arena = a;
    for (uint32_t i = 0; i < free_count && i < 128; i++) {
        ps.names[ps.depth] = free_vars[i];
        ps.name_lens[ps.depth] = (uint32_t)strlen(free_vars[i]);
        ps.depth++;
    }
    return parse_expr(&ps);
}

int terms_alpha_equal(const FlatTerm *a_nodes, int32_t a_idx, const FlatTerm *b_nodes, int32_t b_idx) {
    if (a_idx < 0 || b_idx < 0) return a_idx == b_idx;
    const FlatTerm *a = &a_nodes[a_idx];
    const FlatTerm *b = &b_nodes[b_idx];
    if (a->tag != b->tag) return 0;
    if (a->tag == TM_VAR) return a->data0 == b->data0;
    if (a->tag == TM_LAM) return terms_alpha_equal(a_nodes, (int32_t)a->data0, b_nodes, (int32_t)b->data0);
    return terms_alpha_equal(a_nodes, (int32_t)a->data0, b_nodes, (int32_t)b->data0) &&
           terms_alpha_equal(a_nodes, (int32_t)a->data1, b_nodes, (int32_t)b->data1);
}

static uint64_t hash_rec(const FlatTerm *nodes, int32_t idx, uint64_t h) {
    if (idx < 0) return glorp_fnv1a64_u64(h, 0xdeadULL);
    const FlatTerm *n = &nodes[idx];
    uint64_t buf[3] = { n->tag, n->data0, n->data1 };
    h = XXH64(buf, sizeof(buf), h);
    if (n->tag == TM_LAM) {
        h = hash_rec(nodes, (int32_t)n->data0, h);
    } else if (n->tag == TM_APP) {
        h = hash_rec(nodes, (int32_t)n->data0, h);
        h = hash_rec(nodes, (int32_t)n->data1, h);
    }
    return h;
}

uint64_t hash_normal_form(const FlatTerm *nodes, int32_t idx) {
    return hash_rec(nodes, idx, 0x9e3779b97f4a7c15ULL);
}
