#include "nix.h"

static inline NixTok peek(const NixParser *p) { return p->tokens[p->pos]; }
static inline NixTok peek_at(const NixParser *p, uint32_t off) {
    uint32_t idx = p->pos + off;
    if (idx >= p->tok_cnt) return p->tokens[p->tok_cnt - 1];
    return p->tokens[idx];
}
static inline NixTok advance(NixParser *p) {
    NixTok t = p->tokens[p->pos];
    if (t.kind != NT_EOF) p->pos++;
    return t;
}
static inline bool match(NixParser *p, NixTokKind k) {
    if (peek(p).kind == k) { p->pos++; return true; }
    return false;
}

static int32_t new_node(NixParser *p, NixAstKind kind) {
    if (p->node_cnt >= NIX_MAX_NODES) {
        p->errors++;
        return 0;
    }
    int32_t id = (int32_t)p->node_cnt++;
    memset(&p->nodes[id], 0, sizeof(NixNode));
    p->nodes[id].kind = kind;
    return id;
}

static int32_t parse_expr(NixParser *p);
static int32_t parse_expr_select(NixParser *p);

static uint32_t parse_attrpath(NixParser *p, NixAttrSeg *out, uint32_t cap) {
    uint32_t cnt = 0;
    while (cnt < cap) {
        NixTok t = peek(p);
        if (t.kind == NT_ID || t.kind == NT_KW_OR) {
            advance(p);
            out[cnt++] = (NixAttrSeg){ t.str, t.len, -1 };
        } else if (t.kind == NT_STR_BEGIN) {
            advance(p);
            // Parse interpolated or plain quoted attr segment
            int32_t snode = new_node(p, NA_STR);
            NixInterpPart parts[16];
            uint32_t pc = 0;
            while (peek(p).kind != NT_STR_END && peek(p).kind != NT_EOF && pc < 16) {
                if (peek(p).kind == NT_STR_CHUNK) {
                    NixTok c = advance(p);
                    parts[pc++] = (NixInterpPart){ true, c.str, c.len, -1 };
                } else if (match(p, NT_DOLLAR_BRACE)) {
                    int32_t e = parse_expr(p);
                    match(p, NT_RBRACE);
                    parts[pc++] = (NixInterpPart){ true, NULL, 0, e };
                } else {
                    advance(p);
                }
            }
            match(p, NT_STR_END);
            p->nodes[snode].u.interp.count = pc;
            p->nodes[snode].u.interp.parts = pc ? (NixInterpPart *)glorp_malloc(pc * sizeof(NixInterpPart)) : NULL;
            if (pc) memcpy(p->nodes[snode].u.interp.parts, parts, pc * sizeof(NixInterpPart));
            out[cnt++] = (NixAttrSeg){ NULL, 0, snode };
        } else if (match(p, NT_DOLLAR_BRACE)) {
            int32_t e = parse_expr(p);
            match(p, NT_RBRACE);
            out[cnt++] = (NixAttrSeg){ NULL, 0, e };
        } else {
            break;
        }
        if (!match(p, NT_DOT)) break;
    }
    return cnt;
}

static uint32_t parse_bindings(NixParser *p, NixBinding *out, uint32_t cap, NixTokKind stop_tok) {
    uint32_t cnt = 0;
    while (peek(p).kind != stop_tok && peek(p).kind != NT_EOF && cnt < cap) {
        if (match(p, NT_KW_INHERIT)) {
            int32_t from_expr = -1;
            if (match(p, NT_LPAREN)) {
                from_expr = parse_expr(p);
                if (!match(p, NT_RPAREN)) p->errors++;
            }
            while (peek(p).kind != NT_SEMI && peek(p).kind != NT_EOF && cnt < cap) {
                NixAttrSeg segs[4];
                uint32_t sc = parse_attrpath(p, segs, 4);
                if (sc == 0) {
                    p->errors++;
                    advance(p);
                    break;
                }
                NixBinding b = {0};
                b.segs = (NixAttrSeg *)glorp_malloc(sc * sizeof(NixAttrSeg));
                memcpy(b.segs, segs, sc * sizeof(NixAttrSeg));
                b.seg_cnt = sc;
                b.val_expr = -1;
                b.is_inherit = true;
                b.inherit_from = from_expr;
                out[cnt++] = b;
            }
            if (!match(p, NT_SEMI)) p->errors++;
        } else {
            NixAttrSeg segs[16];
            uint32_t sc = parse_attrpath(p, segs, 16);
            if (sc == 0) {
                p->errors++;
                advance(p);
                continue;
            }
            if (!match(p, NT_ASSIGN)) p->errors++;
            int32_t val = parse_expr(p);
            if (!match(p, NT_SEMI)) p->errors++;
            NixBinding b = {0};
            b.segs = (NixAttrSeg *)glorp_malloc(sc * sizeof(NixAttrSeg));
            memcpy(b.segs, segs, sc * sizeof(NixAttrSeg));
            b.seg_cnt = sc;
            b.val_expr = val;
            out[cnt++] = b;
        }
    }
    return cnt;
}

static bool lookahead_is_lambda_formals(const NixParser *p) {
    // Inside '{', determine whether this is `{ a, b ? c, ... }: body` vs `{ a = 1; }`
    if (peek(p).kind != NT_LBRACE) return false;
    uint32_t i = p->pos + 1;
    uint32_t depth = 1;
    while (i < p->tok_cnt && depth > 0) {
        NixTokKind k = p->tokens[i].kind;
        if (k == NT_LBRACE || k == NT_DOLLAR_BRACE) depth++;
        else if (k == NT_RBRACE) {
            depth--;
            if (depth == 0) {
                uint32_t after = i + 1;
                if (after < p->tok_cnt &&
                    (p->tokens[after].kind == NT_COLON || p->tokens[after].kind == NT_AT)) {
                    return true;
                }
                return false;
            }
        } else if (depth == 1 && (k == NT_SEMI || k == NT_ASSIGN)) {
            return false;
        }
        i++;
    }
    return false;
}

static int32_t parse_formals_lambda(NixParser *p, const char *at_name, uint32_t at_len) {
    match(p, NT_LBRACE);
    NixFormal formals[64];
    uint32_t fcnt = 0;
    bool ellipsis = false;

    while (peek(p).kind != NT_RBRACE && peek(p).kind != NT_EOF && fcnt < 64) {
        if (match(p, NT_ELLIPSIS)) {
            ellipsis = true;
            match(p, NT_COMMA);
            break;
        }
        if (peek(p).kind != NT_ID) {
            p->errors++;
            advance(p);
            break;
        }
        NixTok id = advance(p);
        int32_t def = -1;
        if (match(p, NT_QMARK)) {
            def = parse_expr(p);
        }
        formals[fcnt++] = (NixFormal){ id.str, id.len, def };
        if (!match(p, NT_COMMA)) break;
    }
    if (!match(p, NT_RBRACE)) p->errors++;
    if (!at_name && match(p, NT_AT)) {
        if (peek(p).kind == NT_ID) {
            NixTok id = advance(p);
            at_name = id.str;
            at_len = id.len;
        }
    }
    if (!match(p, NT_COLON)) p->errors++;
    int32_t body = parse_expr(p);

    int32_t n = new_node(p, NA_LAMBDA);
    p->nodes[n].u.lambda.arg_name = at_name;
    p->nodes[n].u.lambda.arg_len = at_len;
    p->nodes[n].u.lambda.has_formals = true;
    p->nodes[n].u.lambda.ellipsis = ellipsis;
    p->nodes[n].u.lambda.formal_cnt = fcnt;
    p->nodes[n].u.lambda.formals = fcnt ? (NixFormal *)glorp_malloc(fcnt * sizeof(NixFormal)) : NULL;
    if (fcnt) memcpy(p->nodes[n].u.lambda.formals, formals, fcnt * sizeof(NixFormal));
    p->nodes[n].u.lambda.body = body;
    return n;
}

static int32_t parse_string_or_path(NixParser *p, bool is_path, bool is_indented) {
    NixTokKind end_k = is_path ? NT_PATH_END : NT_STR_END;
    NixTokKind chunk_k = is_path ? NT_PATH_CHUNK : NT_STR_CHUNK;
    NixInterpPart parts[64];
    uint32_t pc = 0;

    while (peek(p).kind != end_k && peek(p).kind != NT_EOF && pc < 64) {
        if (peek(p).kind == chunk_k) {
            NixTok t = advance(p);
            parts[pc++] = (NixInterpPart){ true, t.str, t.len, -1 };
        } else if (match(p, NT_DOLLAR_BRACE)) {
            int32_t e = parse_expr(p);
            if (!match(p, NT_RBRACE)) p->errors++;
            parts[pc++] = (NixInterpPart){ false, NULL, 0, e };
        } else {
            p->errors++;
            advance(p);
        }
    }
    if (!match(p, end_k)) p->errors++;

    int32_t n = new_node(p, is_path ? NA_PATH : NA_STR);
    p->nodes[n].u.interp.is_indented = is_indented;
    p->nodes[n].u.interp.count = pc;
    p->nodes[n].u.interp.parts = pc ? (NixInterpPart *)glorp_malloc(pc * sizeof(NixInterpPart)) : NULL;
    if (pc) memcpy(p->nodes[n].u.interp.parts, parts, pc * sizeof(NixInterpPart));
    return n;
}

static bool can_start_select(NixTokKind k) {
    switch (k) {
    case NT_ID:
    case NT_INT:
    case NT_FLOAT:
    case NT_STR_BEGIN:
    case NT_IND_STR_BEGIN:
    case NT_PATH_CHUNK:
    case NT_SEARCH_PATH:
    case NT_LPAREN:
    case NT_LBRACK:
    case NT_LBRACE:
    case NT_KW_REC:
        return true;
    default:
        return false;
    }
}

static int32_t parse_simple(NixParser *p) {
    NixTok t = peek(p);
    switch (t.kind) {
    case NT_INT:
        advance(p);
        {
            int32_t n = new_node(p, NA_INT);
            p->nodes[n].u.ival = t.i64_val;
            return n;
        }
    case NT_FLOAT:
        advance(p);
        {
            int32_t n = new_node(p, NA_FLOAT);
            p->nodes[n].u.fval = t.f64_val;
            return n;
        }
    case NT_STR_BEGIN:
        advance(p);
        return parse_string_or_path(p, false, false);
    case NT_IND_STR_BEGIN:
        advance(p);
        return parse_string_or_path(p, false, true);
    case NT_PATH_CHUNK:
        return parse_string_or_path(p, true, false);
    case NT_SEARCH_PATH:
        advance(p);
        {
            int32_t n = new_node(p, NA_SEARCH_PATH);
            p->nodes[n].u.var.name = t.str;
            p->nodes[n].u.var.len = t.len;
            return n;
        }
    case NT_ID:
        advance(p);
        if (t.len == 4 && memcmp(t.str, "true", 4) == 0) {
            int32_t n = new_node(p, NA_BOOL); p->nodes[n].u.bval = true; return n;
        }
        if (t.len == 5 && memcmp(t.str, "false", 5) == 0) {
            int32_t n = new_node(p, NA_BOOL); p->nodes[n].u.bval = false; return n;
        }
        if (t.len == 4 && memcmp(t.str, "null", 4) == 0) {
            return new_node(p, NA_NULL);
        }
        {
            int32_t n = new_node(p, NA_VAR);
            p->nodes[n].u.var.name = t.str;
            p->nodes[n].u.var.len = t.len;
            return n;
        }
    case NT_LPAREN:
        advance(p);
        {
            int32_t inner = parse_expr(p);
            if (!match(p, NT_RPAREN)) p->errors++;
            return inner;
        }
    case NT_LBRACK:
        advance(p);
        {
            int32_t elems[128];
            uint32_t ec = 0;
            while (peek(p).kind != NT_RBRACK && peek(p).kind != NT_EOF && ec < 128) {
                elems[ec++] = parse_expr_select(p);
            }
            if (!match(p, NT_RBRACK)) p->errors++;
            int32_t n = new_node(p, NA_LIST);
            p->nodes[n].u.list.count = ec;
            p->nodes[n].u.list.elems = ec ? (int32_t *)glorp_malloc(ec * sizeof(int32_t)) : NULL;
            if (ec) memcpy(p->nodes[n].u.list.elems, elems, ec * sizeof(int32_t));
            return n;
        }
    case NT_KW_REC:
        advance(p);
        if (!match(p, NT_LBRACE)) p->errors++;
        {
            NixBinding binds[128];
            uint32_t bc = parse_bindings(p, binds, 128, NT_RBRACE);
            if (!match(p, NT_RBRACE)) p->errors++;
            int32_t n = new_node(p, NA_ATTRSET);
            p->nodes[n].u.attrs.is_rec = true;
            p->nodes[n].u.attrs.count = bc;
            p->nodes[n].u.attrs.binds = bc ? (NixBinding *)glorp_malloc(bc * sizeof(NixBinding)) : NULL;
            if (bc) memcpy(p->nodes[n].u.attrs.binds, binds, bc * sizeof(NixBinding));
            return n;
        }
    case NT_LBRACE:
        advance(p);
        {
            NixBinding binds[128];
            uint32_t bc = parse_bindings(p, binds, 128, NT_RBRACE);
            if (!match(p, NT_RBRACE)) p->errors++;
            int32_t n = new_node(p, NA_ATTRSET);
            p->nodes[n].u.attrs.is_rec = false;
            p->nodes[n].u.attrs.count = bc;
            p->nodes[n].u.attrs.binds = bc ? (NixBinding *)glorp_malloc(bc * sizeof(NixBinding)) : NULL;
            if (bc) memcpy(p->nodes[n].u.attrs.binds, binds, bc * sizeof(NixBinding));
            return n;
        }
    default:
        p->errors++;
        advance(p);
        return new_node(p, NA_NULL);
    }
}

static int32_t parse_expr_select(NixParser *p) {
    int32_t base = parse_simple(p);
    if (match(p, NT_DOT)) {
        NixAttrSeg segs[16];
        uint32_t sc = parse_attrpath(p, segs, 16);
        int32_t def = -1;
        if (match(p, NT_KW_OR)) {
            def = parse_expr_select(p);
        }
        int32_t n = new_node(p, NA_SELECT);
        p->nodes[n].u.select.base = base;
        p->nodes[n].u.select.path_cnt = sc;
        p->nodes[n].u.select.path = sc ? (NixAttrSeg *)glorp_malloc(sc * sizeof(NixAttrSeg)) : NULL;
        if (sc) memcpy(p->nodes[n].u.select.path, segs, sc * sizeof(NixAttrSeg));
        p->nodes[n].u.select.def_expr = def;
        return n;
    }
    return base;
}

static int32_t parse_expr_app(NixParser *p) {
    int32_t fn = parse_expr_select(p);
    while (can_start_select(peek(p).kind)) {
        // Don't consume `or` or binary operators
        int32_t arg = parse_expr_select(p);
        int32_t n = new_node(p, NA_APP);
        p->nodes[n].u.pair.left = fn;
        p->nodes[n].u.pair.right = arg;
        fn = n;
    }
    return fn;
}

static int32_t parse_unary(NixParser *p) {
    if (match(p, NT_MINUS)) {
        int32_t n = new_node(p, NA_UNOP);
        p->nodes[n].u.op.op = NT_MINUS;
        p->nodes[n].u.op.left = parse_unary(p);
        return n;
    }
    if (match(p, NT_NOT)) {
        int32_t n = new_node(p, NA_UNOP);
        p->nodes[n].u.op.op = NT_NOT;
        p->nodes[n].u.op.left = parse_unary(p);
        return n;
    }
    return parse_expr_app(p);
}

static int bin_prec(NixTokKind k, bool *right_assoc) {
    *right_assoc = false;
    switch (k) {
    case NT_IMPL:   *right_assoc = true; return 1;
    case NT_OR_OP:  return 2;
    case NT_AND_OP: return 3;
    case NT_EQ:
    case NT_NEQ:    return 4;
    case NT_LT:
    case NT_LE:
    case NT_GT:
    case NT_GE:     return 5;
    case NT_UPDATE: *right_assoc = true; return 6;
    case NT_PLUS:
    case NT_MINUS:  return 7;
    case NT_MUL:
    case NT_DIV:    return 8;
    case NT_CONCAT: *right_assoc = true; return 9;
    default:        return 0;
    }
}

static int32_t parse_binop(NixParser *p, int min_prec) {
    int32_t lhs = parse_unary(p);
    for (;;) {
        NixTokKind k = peek(p).kind;
        if (k == NT_QMARK && min_prec <= 10) {
            advance(p);
            NixAttrSeg segs[16];
            uint32_t sc = parse_attrpath(p, segs, 16);
            int32_t n = new_node(p, NA_HAS_ATTR);
            p->nodes[n].u.select.base = lhs;
            p->nodes[n].u.select.path_cnt = sc;
            p->nodes[n].u.select.path = sc ? (NixAttrSeg *)glorp_malloc(sc * sizeof(NixAttrSeg)) : NULL;
            if (sc) memcpy(p->nodes[n].u.select.path, segs, sc * sizeof(NixAttrSeg));
            lhs = n;
            continue;
        }
        bool ra = false;
        int pr = bin_prec(k, &ra);
        if (pr == 0 || pr < min_prec) break;
        advance(p);
        int32_t rhs = parse_binop(p, ra ? pr : (pr + 1));
        int32_t n = new_node(p, NA_BINOP);
        p->nodes[n].u.op.op = k;
        p->nodes[n].u.op.left = lhs;
        p->nodes[n].u.op.right = rhs;
        lhs = n;
    }
    return lhs;
}

static int32_t parse_expr(NixParser *p) {
    NixTok t = peek(p);
    // Lambda: `x: body` or `x@{ ... }: body`
    if (t.kind == NT_ID && peek_at(p, 1).kind == NT_COLON) {
        advance(p);
        advance(p);
        int32_t body = parse_expr(p);
        int32_t n = new_node(p, NA_LAMBDA);
        p->nodes[n].u.lambda.arg_name = t.str;
        p->nodes[n].u.lambda.arg_len = t.len;
        p->nodes[n].u.lambda.body = body;
        return n;
    }
    if (t.kind == NT_ID && peek_at(p, 1).kind == NT_AT && peek_at(p, 2).kind == NT_LBRACE) {
        advance(p);
        advance(p);
        return parse_formals_lambda(p, t.str, t.len);
    }
    if (t.kind == NT_LBRACE && lookahead_is_lambda_formals(p)) {
        return parse_formals_lambda(p, NULL, 0);
    }
    if (match(p, NT_KW_LET)) {
        NixBinding binds[128];
        uint32_t bc = parse_bindings(p, binds, 128, NT_KW_IN);
        if (!match(p, NT_KW_IN)) p->errors++;
        int32_t body = parse_expr(p);
        int32_t n = new_node(p, NA_LET);
        p->nodes[n].u.let_expr.count = bc;
        p->nodes[n].u.let_expr.binds = bc ? (NixBinding *)glorp_malloc(bc * sizeof(NixBinding)) : NULL;
        if (bc) memcpy(p->nodes[n].u.let_expr.binds, binds, bc * sizeof(NixBinding));
        p->nodes[n].u.let_expr.body = body;
        return n;
    }
    if (match(p, NT_KW_WITH)) {
        int32_t env_e = parse_expr(p);
        if (!match(p, NT_SEMI)) p->errors++;
        int32_t body = parse_expr(p);
        int32_t n = new_node(p, NA_WITH);
        p->nodes[n].u.pair.left = env_e;
        p->nodes[n].u.pair.right = body;
        return n;
    }
    if (match(p, NT_KW_ASSERT)) {
        int32_t cond_e = parse_expr(p);
        if (!match(p, NT_SEMI)) p->errors++;
        int32_t body = parse_expr(p);
        int32_t n = new_node(p, NA_ASSERT);
        p->nodes[n].u.pair.left = cond_e;
        p->nodes[n].u.pair.right = body;
        return n;
    }
    if (match(p, NT_KW_IF)) {
        int32_t c = parse_expr(p);
        if (!match(p, NT_KW_THEN)) p->errors++;
        int32_t th = parse_expr(p);
        if (!match(p, NT_KW_ELSE)) p->errors++;
        int32_t el = parse_expr(p);
        int32_t n = new_node(p, NA_IF);
        p->nodes[n].u.cond.cond = c;
        p->nodes[n].u.cond.then_e = th;
        p->nodes[n].u.cond.else_e = el;
        return n;
    }
    return parse_binop(p, 1);
}

int32_t nix_parse(NixParser *p) {
    p->nodes = (NixNode *)glorp_malloc(NIX_MAX_NODES * sizeof(NixNode));
    p->node_cnt = 0;
    if (peek(p).kind == NT_EOF) return new_node(p, NA_NULL);
    return parse_expr(p);
}
