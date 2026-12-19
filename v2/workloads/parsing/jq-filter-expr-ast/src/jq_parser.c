#include "jq.h"
#include <wasm_simd128.h>

static inline bool is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

static inline bool is_id_start(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static inline bool is_id_cont(char c) {
    return is_id_start(c) || (c >= '0' && c <= '9');
}

static inline bool is_digit(char c) {
    return c >= '0' && c <= '9';
}

static uint32_t pool_push(JqParser *p, const char *s, uint32_t len) {
    if (len == 0) return p->str_len;
    if (p->str_len + len + 1 > p->str_cap) {
        p->errors++;
        return 0;
    }
    uint32_t off = p->str_len;
    memcpy(p->str_pool + off, s, len);
    p->str_pool[off + len] = '\0';
    p->str_len += len + 1;
    return off;
}

static bool tok_eq(const JqParser *p, const JqTok *t, const char *lit) {
    size_t l = strlen(lit);
    if (t->len != l) return false;
    return memcmp(p->str_pool + t->off, lit, l) == 0;
}

static void jq_lex(JqParser *p) {
    const char *s = p->src;
    uint32_t n = p->src_len;
    uint32_t i = 0;

    v128_t v_sp = wasm_i8x16_splat(' ');
    v128_t v_tb = wasm_i8x16_splat('\t');
    v128_t v_nl = wasm_i8x16_splat('\n');
    v128_t v_cr = wasm_i8x16_splat('\r');
    v128_t v_dq = wasm_i8x16_splat('"');
    v128_t v_bs = wasm_i8x16_splat('\\');

    while (i < n && p->tok_cnt < JQ_MAX_TOKENS - 1) {
        // SIMD128 fast whitespace skip
        while (i + 16 <= n) {
            v128_t ch = wasm_v128_load(s + i);
            v128_t ws = wasm_v128_or(
                wasm_v128_or(wasm_i8x16_eq(ch, v_sp), wasm_i8x16_eq(ch, v_tb)),
                wasm_v128_or(wasm_i8x16_eq(ch, v_nl), wasm_i8x16_eq(ch, v_cr))
            );
            int mask = wasm_i8x16_bitmask(ws);
            if (mask == 0xFFFF) {
                i += 16;
                p->simd_chunks++;
            } else {
                int non_ws = __builtin_ctz(~mask & 0xFFFF);
                i += (uint32_t)non_ws;
                break;
            }
        }
        while (i < n && is_ws(s[i])) i++;
        if (i >= n) break;

        if (s[i] == '#') {
            while (i + 16 <= n) {
                v128_t ch = wasm_v128_load(s + i);
                int mask = wasm_i8x16_bitmask(wasm_i8x16_eq(ch, v_nl));
                if (mask != 0) {
                    i += (uint32_t)__builtin_ctz(mask);
                    break;
                }
                i += 16;
                p->simd_chunks++;
            }
            while (i < n && s[i] != '\n') i++;
            continue;
        }

        char c = s[i];
        JqTok t = {0};

        if (c == '.') {
            if (i + 1 < n && s[i + 1] == '.') {
                t.kind = JT_DOTDOT;
                i += 2;
            } else {
                t.kind = JT_DOT;
                i += 1;
            }
        } else if (c == '|') { t.kind = JT_PIPE; i++; }
        else if (c == ',') { t.kind = JT_COMMA; i++; }
        else if (c == ':') { t.kind = JT_COLON; i++; }
        else if (c == ';') { t.kind = JT_SEMI; i++; }
        else if (c == '?') { t.kind = JT_QMARK; i++; }
        else if (c == '(') { t.kind = JT_LPAREN; i++; }
        else if (c == ')') { t.kind = JT_RPAREN; i++; }
        else if (c == '[') { t.kind = JT_LBRACK; i++; }
        else if (c == ']') { t.kind = JT_RBRACK; i++; }
        else if (c == '{') { t.kind = JT_LBRACE; i++; }
        else if (c == '}') { t.kind = JT_RBRACE; i++; }
        else if (c == '+') { t.kind = JT_PLUS; i++; }
        else if (c == '-') { t.kind = JT_MINUS; i++; }
        else if (c == '*') { t.kind = JT_STAR; i++; }
        else if (c == '%') { t.kind = JT_PCT; i++; }
        else if (c == '/') {
            if (i + 1 < n && s[i + 1] == '/') { t.kind = JT_ALT; i += 2; }
            else { t.kind = JT_SLASH; i++; }
        } else if (c == '=' && i + 1 < n && s[i + 1] == '=') {
            t.kind = JT_EQ; i += 2;
        } else if (c == '!' && i + 1 < n && s[i + 1] == '=') {
            t.kind = JT_NE; i += 2;
        } else if (c == '<') {
            if (i + 1 < n && s[i + 1] == '=') { t.kind = JT_LE; i += 2; }
            else { t.kind = JT_LT; i++; }
        } else if (c == '>') {
            if (i + 1 < n && s[i + 1] == '=') { t.kind = JT_GE; i += 2; }
            else { t.kind = JT_GT; i++; }
        } else if (c == '$') {
            i++;
            uint32_t st = i;
            while (i < n && is_id_cont(s[i])) i++;
            t.kind = JT_VAR;
            t.len = i - st;
            t.off = pool_push(p, s + st, t.len);
        } else if (c == '"') {
            i++;
            uint32_t out_off = p->str_len;
            uint32_t out_len = 0;
            while (i < n && s[i] != '"') {
                // SIMD128 fast string scan up to quote or backslash
                uint32_t seg = i;
                while (i + 16 <= n) {
                    v128_t ch = wasm_v128_load(s + i);
                    v128_t hit = wasm_v128_or(wasm_i8x16_eq(ch, v_dq), wasm_i8x16_eq(ch, v_bs));
                    int mask = wasm_i8x16_bitmask(hit);
                    if (mask != 0) {
                        i += (uint32_t)__builtin_ctz(mask);
                        break;
                    }
                    i += 16;
                    p->simd_chunks++;
                }
                while (i < n && s[i] != '"' && s[i] != '\\') i++;
                uint32_t run = i - seg;
                if (run > 0 && p->str_len + run + 1 < p->str_cap) {
                    memcpy(p->str_pool + p->str_len, s + seg, run);
                    p->str_len += run;
                    out_len += run;
                }
                if (i < n && s[i] == '\\') {
                    i++;
                    if (i < n) {
                        char esc = s[i++];
                        char ch_out = esc;
                        if (esc == 'n') ch_out = '\n';
                        else if (esc == 't') ch_out = '\t';
                        else if (esc == 'r') ch_out = '\r';
                        if (p->str_len + 1 < p->str_cap) {
                            p->str_pool[p->str_len++] = ch_out;
                            out_len++;
                        }
                    }
                }
            }
            if (i < n && s[i] == '"') i++;
            else p->errors++;
            if (p->str_len < p->str_cap) p->str_pool[p->str_len++] = '\0';
            t.kind = JT_STR;
            t.off = out_off;
            t.len = out_len;
        } else if (is_digit(c)) {
            uint32_t st = i;
            double v = 0.0;
            while (i < n && is_digit(s[i])) {
                v = v * 10.0 + (double)(s[i] - '0');
                i++;
            }
            if (i < n && s[i] == '.') {
                i++;
                double frac = 0.1;
                while (i < n && is_digit(s[i])) {
                    v += (double)(s[i] - '0') * frac;
                    frac *= 0.1;
                    i++;
                }
            }
            t.kind = JT_NUM;
            t.off = st;
            t.len = i - st;
            t.num_val = v;
        } else if (is_id_start(c)) {
            uint32_t st = i;
            while (i < n && is_id_cont(s[i])) i++;
            uint32_t len = i - st;
            t.off = pool_push(p, s + st, len);
            t.len = len;
            if      (tok_eq(p, &t, "true"))  t.kind = JT_KW_TRUE;
            else if (tok_eq(p, &t, "false")) t.kind = JT_KW_FALSE;
            else if (tok_eq(p, &t, "null"))  t.kind = JT_KW_NULL;
            else if (tok_eq(p, &t, "and"))   t.kind = JT_KW_AND;
            else if (tok_eq(p, &t, "or"))    t.kind = JT_KW_OR;
            else if (tok_eq(p, &t, "not"))   t.kind = JT_KW_NOT;
            else if (tok_eq(p, &t, "if"))    t.kind = JT_KW_IF;
            else if (tok_eq(p, &t, "then"))  t.kind = JT_KW_THEN;
            else if (tok_eq(p, &t, "elif"))  t.kind = JT_KW_ELIF;
            else if (tok_eq(p, &t, "else"))  t.kind = JT_KW_ELSE;
            else if (tok_eq(p, &t, "end"))   t.kind = JT_KW_END;
            else if (tok_eq(p, &t, "try"))   t.kind = JT_KW_TRY;
            else if (tok_eq(p, &t, "catch")) t.kind = JT_KW_CATCH;
            else if (tok_eq(p, &t, "as"))    t.kind = JT_KW_AS;
            else                             t.kind = JT_IDENT;
        } else {
            t.kind = JT_ERR;
            p->errors++;
            i++;
        }
        p->tokens[p->tok_cnt++] = t;
    }
    p->tokens[p->tok_cnt].kind = JT_EOF;
}

void jq_parser_init(JqParser *p, const char *src, uint32_t len) {
    memset(p, 0, sizeof(*p));
    p->src = src;
    p->src_len = len;
    p->str_cap = 32768;
    p->str_pool = (char *)glorp_malloc(p->str_cap);
    p->str_pool[0] = '\0';
    p->str_len = 1;
    jq_lex(p);
}

static inline JqTok peek(const JqParser *p) { return p->tokens[p->pos]; }
static inline JqTok advance(JqParser *p) {
    JqTok t = p->tokens[p->pos];
    if (t.kind != JT_EOF) p->pos++;
    return t;
}
static inline bool match(JqParser *p, JqTokKind k) {
    if (peek(p).kind == k) { p->pos++; return true; }
    return false;
}

static int32_t new_node(JqParser *p, JqNodeKind kind) {
    if (p->node_cnt >= JQ_MAX_NODES) {
        p->errors++;
        return 0;
    }
    int32_t id = (int32_t)p->node_cnt++;
    memset(&p->nodes[id], 0, sizeof(JqNode));
    p->nodes[id].kind = kind;
    p->nodes[id].left = -1;
    p->nodes[id].right = -1;
    p->nodes[id].third = -1;
    return id;
}

static int32_t parse_expr(JqParser *p);
static int32_t parse_comma(JqParser *p);

static int32_t parse_postfix(JqParser *p, int32_t base) {
    for (;;) {
        JqTokKind k = peek(p).kind;
        if (k == JT_LBRACK) {
            advance(p);
            if (match(p, JT_RBRACK)) {
                int32_t n = new_node(p, JN_ITER);
                p->nodes[n].left = base;
                base = n;
            } else if (match(p, JT_COLON)) {
                int32_t end_e = -1;
                if (peek(p).kind != JT_RBRACK) end_e = parse_expr(p);
                match(p, JT_RBRACK);
                int32_t n = new_node(p, JN_SLICE);
                p->nodes[n].left = base;
                p->nodes[n].right = -1;
                p->nodes[n].third = end_e;
                base = n;
            } else {
                int32_t idx_e = parse_expr(p);
                if (match(p, JT_COLON)) {
                    int32_t end_e = -1;
                    if (peek(p).kind != JT_RBRACK) end_e = parse_expr(p);
                    match(p, JT_RBRACK);
                    int32_t n = new_node(p, JN_SLICE);
                    p->nodes[n].left = base;
                    p->nodes[n].right = idx_e;
                    p->nodes[n].third = end_e;
                    base = n;
                } else {
                    match(p, JT_RBRACK);
                    int32_t n = new_node(p, JN_INDEX);
                    p->nodes[n].left = base;
                    p->nodes[n].right = idx_e;
                    base = n;
                }
            }
        } else if (k == JT_DOT) {
            advance(p);
            if (peek(p).kind == JT_IDENT || peek(p).kind == JT_STR) {
                JqTok fld = advance(p);
                int32_t n = new_node(p, JN_FIELD);
                p->nodes[n].left = base;
                p->nodes[n].str_off = fld.off;
                p->nodes[n].str_len = fld.len;
                base = n;
            } else {
                p->errors++;
                break;
            }
        } else if (k == JT_QMARK) {
            advance(p);
            int32_t n = new_node(p, JN_OPT);
            p->nodes[n].left = base;
            base = n;
        } else {
            break;
        }
    }
    return base;
}

static int32_t parse_if_tail(JqParser *p) {
    int32_t cond = parse_expr(p);
    if (!match(p, JT_KW_THEN)) p->errors++;
    int32_t then_b = parse_expr(p);
    int32_t else_b = -1;
    if (match(p, JT_KW_ELIF)) {
        else_b = parse_if_tail(p);
    } else if (match(p, JT_KW_ELSE)) {
        else_b = parse_expr(p);
        if (!match(p, JT_KW_END)) p->errors++;
    } else {
        if (!match(p, JT_KW_END)) p->errors++;
    }
    int32_t n = new_node(p, JN_IF);
    p->nodes[n].left = cond;
    p->nodes[n].right = then_b;
    p->nodes[n].third = else_b;
    return n;
}

static int32_t parse_object(JqParser *p) {
    JqObjEntry tmp[64];
    uint32_t cnt = 0;

    while (peek(p).kind != JT_RBRACE && peek(p).kind != JT_EOF && cnt < 64) {
        JqObjEntry ent = {0};
        ent.key_node = -1;
        ent.val_node = -1;
        JqTok t = peek(p);

        if (t.kind == JT_LPAREN) {
            advance(p);
            ent.key_node = parse_expr(p);
            match(p, JT_RPAREN);
            if (!match(p, JT_COLON)) p->errors++;
            ent.val_node = parse_comma(p);
        } else if (t.kind == JT_IDENT || t.kind == JT_STR) {
            advance(p);
            ent.key_off = t.off;
            ent.key_len = t.len;
            if (match(p, JT_COLON)) {
                ent.val_node = parse_comma(p);
            } else {
                ent.is_shorthand = 1;
            }
        } else {
            p->errors++;
            advance(p);
            continue;
        }
        tmp[cnt++] = ent;
        if (!match(p, JT_COMMA)) break;
    }
    if (!match(p, JT_RBRACE)) p->errors++;

    int32_t n = new_node(p, JN_OBJECT);
    if (cnt > 0 && p->entry_cnt + cnt <= JQ_MAX_ENTRIES) {
        p->nodes[n].entry_off = p->entry_cnt;
        p->nodes[n].entry_cnt = cnt;
        memcpy(&p->entries[p->entry_cnt], tmp, cnt * sizeof(JqObjEntry));
        p->entry_cnt += cnt;
    }
    return n;
}

static int32_t parse_primary(JqParser *p) {
    JqTok t = peek(p);
    switch (t.kind) {
    case JT_DOTDOT:
        advance(p);
        return parse_postfix(p, new_node(p, JN_RECURSE));

    case JT_DOT: {
        advance(p);
        int32_t base;
        if (peek(p).kind == JT_IDENT || peek(p).kind == JT_STR) {
            JqTok fld = advance(p);
            base = new_node(p, JN_FIELD);
            p->nodes[base].left = -1;
            p->nodes[base].str_off = fld.off;
            p->nodes[base].str_len = fld.len;
        } else {
            base = new_node(p, JN_IDENTITY);
        }
        return parse_postfix(p, base);
    }

    case JT_LPAREN: {
        advance(p);
        int32_t inner = parse_expr(p);
        if (!match(p, JT_RPAREN)) p->errors++;
        return parse_postfix(p, inner);
    }

    case JT_LBRACK: {
        advance(p);
        int32_t arr = new_node(p, JN_ARRAY);
        if (!match(p, JT_RBRACK)) {
            p->nodes[arr].left = parse_expr(p);
            if (!match(p, JT_RBRACK)) p->errors++;
        }
        return parse_postfix(p, arr);
    }

    case JT_LBRACE:
        advance(p);
        return parse_postfix(p, parse_object(p));

    case JT_VAR: {
        advance(p);
        int32_t n = new_node(p, JN_VAR);
        p->nodes[n].str_off = t.off;
        p->nodes[n].str_len = t.len;
        return parse_postfix(p, n);
    }

    case JT_STR: {
        advance(p);
        int32_t n = new_node(p, JN_LITERAL);
        p->nodes[n].lit_kind = JLIT_STR;
        p->nodes[n].str_off = t.off;
        p->nodes[n].str_len = t.len;
        return n;
    }

    case JT_NUM: {
        advance(p);
        int32_t n = new_node(p, JN_LITERAL);
        p->nodes[n].lit_kind = JLIT_NUM;
        p->nodes[n].num_val = t.num_val;
        return n;
    }

    case JT_KW_TRUE:
    case JT_KW_FALSE: {
        advance(p);
        int32_t n = new_node(p, JN_LITERAL);
        p->nodes[n].lit_kind = JLIT_BOOL;
        p->nodes[n].num_val = (t.kind == JT_KW_TRUE) ? 1.0 : 0.0;
        return n;
    }

    case JT_KW_NULL: {
        advance(p);
        int32_t n = new_node(p, JN_LITERAL);
        p->nodes[n].lit_kind = JLIT_NULL;
        return n;
    }

    case JT_KW_IF:
        advance(p);
        return parse_postfix(p, parse_if_tail(p));

    case JT_KW_TRY: {
        advance(p);
        int32_t body = parse_comma(p);
        int32_t handler = -1;
        if (match(p, JT_KW_CATCH)) {
            handler = parse_comma(p);
        }
        int32_t n = new_node(p, JN_TRY);
        p->nodes[n].left = body;
        p->nodes[n].right = handler;
        return n;
    }

    case JT_IDENT: {
        advance(p);
        int32_t n = new_node(p, JN_CALL);
        p->nodes[n].str_off = t.off;
        p->nodes[n].str_len = t.len;
        if (match(p, JT_LPAREN)) {
            if (!match(p, JT_RPAREN)) {
                p->nodes[n].left = parse_expr(p);
                if (match(p, JT_SEMI)) {
                    p->nodes[n].right = parse_expr(p);
                }
                if (!match(p, JT_RPAREN)) p->errors++;
            }
        }
        return parse_postfix(p, n);
    }

    default:
        p->errors++;
        advance(p);
        return new_node(p, JN_IDENTITY);
    }
}

static int32_t parse_unary(JqParser *p) {
    if (match(p, JT_MINUS)) {
        int32_t n = new_node(p, JN_UNOP);
        p->nodes[n].op = JT_MINUS;
        p->nodes[n].left = parse_unary(p);
        return n;
    }
    if (match(p, JT_KW_NOT)) {
        int32_t n = new_node(p, JN_UNOP);
        p->nodes[n].op = JT_KW_NOT;
        p->nodes[n].left = parse_unary(p);
        return n;
    }
    return parse_primary(p);
}

static int prec_of(JqTokKind k) {
    switch (k) {
    case JT_ALT:    return 1;
    case JT_KW_OR:  return 2;
    case JT_KW_AND: return 3;
    case JT_EQ:
    case JT_NE:
    case JT_LT:
    case JT_LE:
    case JT_GT:
    case JT_GE:     return 4;
    case JT_PLUS:
    case JT_MINUS:  return 5;
    case JT_STAR:
    case JT_SLASH:
    case JT_PCT:    return 6;
    default:        return 0;
    }
}

static int32_t parse_binop(JqParser *p, int min_prec) {
    int32_t lhs = parse_unary(p);
    for (;;) {
        JqTokKind op = peek(p).kind;
        int pr = prec_of(op);
        if (pr < min_prec || pr == 0) break;
        advance(p);
        int32_t rhs = parse_binop(p, pr + 1);
        int32_t n = new_node(p, JN_BINOP);
        p->nodes[n].op = op;
        p->nodes[n].left = lhs;
        p->nodes[n].right = rhs;
        lhs = n;
    }
    return lhs;
}

static int32_t parse_comma(JqParser *p) {
    int32_t lhs = parse_binop(p, 1);
    while (match(p, JT_COMMA)) {
        int32_t rhs = parse_binop(p, 1);
        int32_t n = new_node(p, JN_COMMA);
        p->nodes[n].left = lhs;
        p->nodes[n].right = rhs;
        lhs = n;
    }
    return lhs;
}

static int32_t parse_expr(JqParser *p) {
    int32_t lhs = parse_comma(p);
    if (match(p, JT_KW_AS)) {
        JqTok v = advance(p);
        if (v.kind != JT_VAR) p->errors++;
        if (!match(p, JT_PIPE)) p->errors++;
        int32_t body = parse_expr(p);
        int32_t n = new_node(p, JN_AS);
        p->nodes[n].left = lhs;
        p->nodes[n].right = body;
        p->nodes[n].str_off = v.off;
        p->nodes[n].str_len = v.len;
        return n;
    }
    if (match(p, JT_PIPE)) {
        int32_t rhs = parse_expr(p);
        int32_t n = new_node(p, JN_PIPE);
        p->nodes[n].left = lhs;
        p->nodes[n].right = rhs;
        return n;
    }
    return lhs;
}

int32_t jq_parse(JqParser *p) {
    if (peek(p).kind == JT_EOF) return new_node(p, JN_IDENTITY);
    return parse_expr(p);
}
