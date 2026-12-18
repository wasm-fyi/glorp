#include "lexer.h"
#include "glorp_shim.h"

static int is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static int is_digit(char c) {
    return c >= '0' && c <= '9';
}

static uint32_t fnv32(const char *s, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++) {
        h ^= (uint32_t)(uint8_t)s[i];
        h *= 16777619u;
    }
    return h;
}

void lex_dsl(const char *src, TokenStream *out) {
    size_t cap = 64;
    size_t n = 0;
    Token *buf = (Token *)glorp_malloc(cap * sizeof(Token));
    out->lex_errors = 0;
    out->pos = 0;

    const char *p = src;
    while (*p != '\0') {
        char c = *p;
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
            p++;
            continue;
        }
        if (c == '/' && p[1] == '/') {
            p += 2;
            while (*p && *p != '\n') p++;
            continue;
        }

        if (n + 2 >= cap) {
            cap *= 2;
            buf = (Token *)glorp_realloc(buf, cap * sizeof(Token));
        }

        if (is_alpha(c)) {
            const char *s = p++;
            while (is_alpha(*p) || is_digit(*p)) p++;
            uint16_t ln = (uint16_t)(p - s);
            buf[n++] = (Token){ TOK_IDENT, 0, fnv32(s, ln), s, ln };
            continue;
        }

        if (is_digit(c)) {
            const char *s = p;
            int64_t v = 0;
            if (c == '0' && (p[1] == 'x' || p[1] == 'X')) {
                p += 2;
                while ((*p >= '0' && *p <= '9') || (*p >= 'a' && *p <= 'f') || (*p >= 'A' && *p <= 'F')) {
                    char hc = *p++;
                    int d = (hc <= '9') ? (hc - '0') : ((hc >= 'a') ? (hc - 'a' + 10) : (hc - 'A' + 10));
                    v = (v << 4) | d;
                }
            } else {
                while (is_digit(*p)) {
                    v = v * 10 + (*p - '0');
                    p++;
                }
            }
            buf[n++] = (Token){ TOK_INT, v, 0, s, (uint16_t)(p - s) };
            continue;
        }

        TokenKind tk = TOK_ERR;
        int adv = 1;
        switch (c) {
            case '(': tk = TOK_LPAREN; break;
            case ')': tk = TOK_RPAREN; break;
            case '[': tk = TOK_LBRACKET; break;
            case ']': tk = TOK_RBRACKET; break;
            case ',': tk = TOK_COMMA; break;
            case ';': tk = TOK_SEMI; break;
            case '?': tk = TOK_QUESTION; break;
            case ':': tk = TOK_COLON; break;
            case '^': tk = TOK_CARET; break;
            case '~': tk = TOK_TILDE; break;
            case '/': tk = TOK_SLASH; break;
            case '%': tk = TOK_PERCENT; break;
            case '+':
                if (p[1] == '+') { tk = TOK_PLUSPLUS; adv = 2; }
                else tk = TOK_PLUS;
                break;
            case '-':
                if (p[1] == '-') { tk = TOK_MINUSMINUS; adv = 2; }
                else tk = TOK_MINUS;
                break;
            case '*':
                if (p[1] == '*') { tk = TOK_POW; adv = 2; }
                else tk = TOK_STAR;
                break;
            case '=':
                if (p[1] == '=') { tk = TOK_EQEQ; adv = 2; }
                else tk = TOK_ASSIGN;
                break;
            case '!':
                if (p[1] == '=') { tk = TOK_NE; adv = 2; }
                else tk = TOK_BANG;
                break;
            case '<':
                if (p[1] == '<') { tk = TOK_SHL; adv = 2; }
                else if (p[1] == '=') { tk = TOK_LE; adv = 2; }
                else tk = TOK_LT;
                break;
            case '>':
                if (p[1] == '>') { tk = TOK_SHR; adv = 2; }
                else if (p[1] == '=') { tk = TOK_GE; adv = 2; }
                else tk = TOK_GT;
                break;
            case '&':
                if (p[1] == '&') { tk = TOK_ANDAND; adv = 2; }
                else tk = TOK_AMP;
                break;
            case '|':
                if (p[1] == '|') { tk = TOK_OROR; adv = 2; }
                else tk = TOK_PIPE;
                break;
            default:
                out->lex_errors++;
                tk = TOK_ERR;
                break;
        }
        buf[n++] = (Token){ tk, 0, 0, p, (uint16_t)adv };
        p += adv;
    }

    buf[n++] = (Token){ TOK_EOF, 0, 0, p, 0 };
    out->tokens = buf;
    out->count = n;
}
