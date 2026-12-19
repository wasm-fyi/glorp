#include "sqli_lexer.h"
#include "sqli_keywords.h"
#include "string.h"

static inline bool is_space(uint8_t c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\v' || c == '\f';
}

static inline bool is_digit(uint8_t c) {
    return c >= '0' && c <= '9';
}

static inline int hex_val(uint8_t c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static inline bool is_ident_start(uint8_t c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static inline bool is_ident_cont(uint8_t c) {
    return is_ident_start(c) || is_digit(c) || c == '$';
}

size_t sqli_url_decode(const char *src, size_t len, char *dst, size_t cap) {
    size_t w = 0;
    for (size_t i = 0; i < len && w + 1 < cap; i++) {
        if (src[i] == '+') {
            dst[w++] = ' ';
        } else if (src[i] == '%' && i + 2 < len) {
            int hi = hex_val((uint8_t)src[i + 1]);
            int lo = hex_val((uint8_t)src[i + 2]);
            if (hi >= 0 && lo >= 0) {
                dst[w++] = (char)((hi << 4) | lo);
                i += 2;
                continue;
            }
            dst[w++] = src[i];
        } else {
            dst[w++] = src[i];
        }
    }
    dst[w] = '\0';
    return w;
}

static void assign_tok(SqliToken *t, char type, const char *s, size_t start, size_t end) {
    memset(t, 0, sizeof(*t));
    t->type = type;
    t->pos = (uint16_t)start;
    size_t n = end - start;
    if (n >= SQLI_MAX_TOK_LEN) n = SQLI_MAX_TOK_LEN - 1u;
    memcpy(t->val, s + start, n);
    t->val[n] = '\0';
    t->len = (uint8_t)n;
    t->count = 1;
}

void sqli_lexer_init(SqliLexer *lx, const char *s, size_t len, SqliDialect dialect, uint32_t flags) {
    memset(lx, 0, sizeof(*lx));
    lx->s = s;
    lx->slen = len;
    lx->dialect = dialect;
    lx->flags = flags;
}

static bool parse_string(SqliLexer *lx, char delim, SqliToken *out) {
    size_t start = lx->pos;
    size_t p = start + 1;
    bool allow_bs = (lx->dialect == DIALECT_MYSQL || lx->dialect == DIALECT_PGSQL);
    while (p < lx->slen) {
        char c = lx->s[p];
        if (allow_bs && c == '\\' && p + 1 < lx->slen) {
            p += 2;
            continue;
        }
        if (c == delim) {
            if (p + 1 < lx->slen && lx->s[p + 1] == delim) {
                p += 2;
                continue;
            }
            p++;
            assign_tok(out, TOK_STRING, lx->s, start, p);
            out->str_open = delim;
            out->str_close = delim;
            lx->pos = p;
            return true;
        }
        p++;
    }
    assign_tok(out, TOK_STRING, lx->s, start, lx->slen);
    out->str_open = delim;
    out->str_close = '\0';
    lx->pos = lx->slen;
    return true;
}

static bool parse_dollar_string(SqliLexer *lx, SqliToken *out) {
    size_t start = lx->pos;
    size_t p = start + 1;
    while (p < lx->slen && lx->s[p] != '$') {
        if (!is_ident_cont((uint8_t)lx->s[p])) return false;
        p++;
    }
    if (p >= lx->slen) return false;
    p++; /* past closing '$' of opening tag */
    size_t tag_len = p - start;
    while (p + tag_len <= lx->slen) {
        if (memcmp(lx->s + p, lx->s + start, tag_len) == 0) {
            p += tag_len;
            assign_tok(out, TOK_STRING, lx->s, start, p);
            out->str_open = '$';
            out->str_close = '$';
            lx->pos = p;
            return true;
        }
        p++;
    }
    assign_tok(out, TOK_STRING, lx->s, start, lx->slen);
    out->str_open = '$';
    lx->pos = lx->slen;
    return true;
}

bool sqli_lexer_next(SqliLexer *lx, SqliToken *out) {
    const char *s = lx->s;
    size_t len = lx->slen;

    /* Special initial state if probing inside single/double quote context */
    if (lx->pos == 0 && (lx->flags & (SQLI_FLAG_QUOTE_SINGLE | SQLI_FLAG_QUOTE_DOUBLE))) {
        char q = (lx->flags & SQLI_FLAG_QUOTE_SINGLE) ? '\'' : '"';
        size_t p = 0;
        while (p < len) {
            if (s[p] == '\\' && p + 1 < len) { p += 2; continue; }
            if (s[p] == q) {
                if (p + 1 < len && s[p + 1] == q) { p += 2; continue; }
                p++;
                assign_tok(out, TOK_STRING, s, 0, p);
                out->str_open = '\0';
                out->str_close = q;
                lx->pos = p;
                lx->stats_tokens++;
                return true;
            }
            p++;
        }
        lx->flags &= ~(SQLI_FLAG_QUOTE_SINGLE | SQLI_FLAG_QUOTE_DOUBLE);
    }

    while (lx->pos < len) {
        uint8_t c = (uint8_t)s[lx->pos];
        if (is_space(c)) {
            lx->pos++;
            continue;
        }

        size_t start = lx->pos;

        /* Comments: -- , # , block comments */
        if (c == '#' && lx->dialect == DIALECT_MYSQL) {
            size_t p = start + 1;
            while (p < len && s[p] != '\n' && s[p] != '\r') p++;
            assign_tok(out, TOK_COMMENT, s, start, p);
            lx->pos = p;
            lx->stats_comments++;
            lx->stats_tokens++;
            return true;
        }
        if (c == '-' && start + 1 < len && s[start + 1] == '-') {
            size_t p = start + 2;
            while (p < len && s[p] != '\n' && s[p] != '\r') p++;
            assign_tok(out, TOK_COMMENT, s, start, p);
            lx->pos = p;
            lx->stats_comments++;
            lx->stats_tokens++;
            return true;
        }
        if (c == '/' && start + 1 < len && s[start + 1] == '*') {
            /* MySQL conditional comment bang-50000 */
            if (lx->dialect == DIALECT_MYSQL && start + 2 < len && s[start + 2] == '!') {
                size_t p = start + 3;
                while (p < len && is_digit((uint8_t)s[p])) p++;
                lx->pos = p;
                lx->stats_comments++;
                continue;
            }
            size_t p = start + 2;
            while (p + 1 < len && !(s[p] == '*' && s[p + 1] == '/')) p++;
            if (p + 1 < len) p += 2;
            else p = len;
            assign_tok(out, TOK_COMMENT, s, start, p);
            lx->pos = p;
            lx->stats_comments++;
            lx->stats_tokens++;
            return true;
        }
        if (c == '*' && start + 1 < len && s[start + 1] == '/' && lx->dialect == DIALECT_MYSQL) {
            lx->pos = start + 2;
            continue;
        }

        /* Strings */
        if (c == '\'' || c == '"') {
            parse_string(lx, (char)c, out);
            lx->stats_tokens++;
            return true;
        }
        if (c == '`' && lx->dialect == DIALECT_MYSQL) {
            parse_string(lx, '`', out);
            out->type = TOK_BAREWORD;
            lx->stats_tokens++;
            return true;
        }
        if (c == '[' && lx->dialect == DIALECT_MSSQL) {
            size_t p = start + 1;
            while (p < len && s[p] != ']') p++;
            if (p < len) p++;
            assign_tok(out, TOK_BAREWORD, s, start, p);
            lx->pos = p;
            lx->stats_tokens++;
            return true;
        }
        if (c == '$' && lx->dialect == DIALECT_PGSQL) {
            if (parse_dollar_string(lx, out)) {
                lx->stats_tokens++;
                return true;
            }
        }
        if ((c == 'E' || c == 'e' || c == 'N' || c == 'n' || c == 'X' || c == 'x') &&
            start + 1 < len && s[start + 1] == '\'') {
            lx->pos = start + 1;
            parse_string(lx, '\'', out);
            lx->stats_tokens++;
            return true;
        }

        /* Variables: @var, @@version, :param, $1 */
        if (c == '@') {
            size_t p = start + 1;
            if (p < len && s[p] == '@') p++;
            while (p < len && (is_ident_cont((uint8_t)s[p]) || s[p] == '.')) p++;
            assign_tok(out, TOK_VARIABLE, s, start, p);
            lx->pos = p;
            lx->stats_tokens++;
            return true;
        }

        /* Numbers (decimal, hex 0x, bin 0b, float/sci) */
        if (is_digit(c) || (c == '.' && start + 1 < len && is_digit((uint8_t)s[start + 1]))) {
            size_t p = start;
            if (c == '0' && p + 1 < len && (s[p + 1] == 'x' || s[p + 1] == 'X')) {
                p += 2;
                while (p < len && hex_val((uint8_t)s[p]) >= 0) p++;
            } else if (c == '0' && p + 1 < len && (s[p + 1] == 'b' || s[p + 1] == 'B')) {
                p += 2;
                while (p < len && (s[p] == '0' || s[p] == '1')) p++;
            } else {
                while (p < len && is_digit((uint8_t)s[p])) p++;
                if (p < len && s[p] == '.') {
                    p++;
                    while (p < len && is_digit((uint8_t)s[p])) p++;
                }
                if (p < len && (s[p] == 'e' || s[p] == 'E')) {
                    size_t ep = p + 1;
                    if (ep < len && (s[ep] == '+' || s[ep] == '-')) ep++;
                    if (ep < len && is_digit((uint8_t)s[ep])) {
                        p = ep;
                        while (p < len && is_digit((uint8_t)s[p])) p++;
                    }
                }
            }
            assign_tok(out, TOK_NUMBER, s, start, p);
            lx->pos = p;
            lx->stats_tokens++;
            return true;
        }

        /* Identifiers / Keywords / Functions */
        if (is_ident_start(c)) {
            size_t p = start + 1;
            while (p < len && is_ident_cont((uint8_t)s[p])) p++;
            size_t klen = p - start;
            char ktype = sqli_lookup_keyword(s + start, klen, lx->dialect);
            /* Peek ahead for '(' -> promotes bareword to function */
            size_t q = p;
            while (q < len && is_space((uint8_t)s[q])) q++;
            if (ktype == TOK_BAREWORD && q < len && s[q] == '(') {
                ktype = TOK_FUNCTION;
            }
            assign_tok(out, ktype, s, start, p);
            lx->pos = p;
            lx->stats_tokens++;
            return true;
        }

        /* Punctuation & Operators */
        lx->pos = start + 1;
        switch (c) {
        case '(': assign_tok(out, TOK_LEFTPARENS, s, start, start + 1); lx->stats_tokens++; return true;
        case ')': assign_tok(out, TOK_RIGHTPARENS, s, start, start + 1); lx->stats_tokens++; return true;
        case '{': assign_tok(out, TOK_LEFTBRACE, s, start, start + 1); lx->stats_tokens++; return true;
        case '}': assign_tok(out, TOK_RIGHTBRACE, s, start, start + 1); lx->stats_tokens++; return true;
        case ',': assign_tok(out, TOK_COMMA, s, start, start + 1); lx->stats_tokens++; return true;
        case ';': assign_tok(out, TOK_SEMICOLON, s, start, start + 1); lx->stats_tokens++; return true;
        case '.': assign_tok(out, TOK_DOT, s, start, start + 1); lx->stats_tokens++; return true;
        case '\\': assign_tok(out, TOK_BACKSLASH, s, start, start + 1); lx->stats_tokens++; return true;
        case ':':
            if (start + 1 < len && s[start + 1] == ':') {
                lx->pos = start + 2;
                assign_tok(out, TOK_OPERATOR, s, start, start + 2);
            } else {
                assign_tok(out, TOK_COLON, s, start, start + 1);
            }
            lx->stats_tokens++;
            return true;
        case '|':
            if (start + 1 < len && s[start + 1] == '|') {
                lx->pos = start + 2;
                assign_tok(out, TOK_LOGIC_OP, s, start, start + 2);
            } else {
                assign_tok(out, TOK_OPERATOR, s, start, start + 1);
            }
            lx->stats_tokens++;
            return true;
        case '&':
            if (start + 1 < len && s[start + 1] == '&') {
                lx->pos = start + 2;
                assign_tok(out, TOK_LOGIC_OP, s, start, start + 2);
            } else {
                assign_tok(out, TOK_OPERATOR, s, start, start + 1);
            }
            lx->stats_tokens++;
            return true;
        case '=':
        case '<':
        case '>':
        case '!':
        case '+':
        case '-':
        case '*':
        case '/':
        case '%':
        case '^':
        case '~': {
            size_t p = start + 1;
            if (p < len && (s[p] == '=' || s[p] == '>' || s[p] == '<')) p++;
            lx->pos = p;
            assign_tok(out, TOK_OPERATOR, s, start, p);
            lx->stats_tokens++;
            return true;
        }
        default:
            assign_tok(out, TOK_UNKNOWN, s, start, start + 1);
            lx->stats_tokens++;
            return true;
        }
    }
    return false;
}
