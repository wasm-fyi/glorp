#include "compiler.h"

static bool is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static bool is_digit(char c) {
    return c >= '0' && c <= '9';
}

static bool is_xdigit(char c) {
    return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    return 10 + (c - 'A');
}

static void tl_push(TokenList *tl, Token t) {
    if (tl->count == tl->cap) {
        tl->cap = tl->cap ? tl->cap * 2 : 512;
        tl->tokens = (Token *)glorp_realloc(tl->tokens, tl->cap * sizeof(Token));
    }
    tl->tokens[tl->count++] = t;
}

static TokenKind match_kw(const char *s, uint32_t len) {
    if (len == 2 && memcmp(s, "if", 2) == 0) return TOK_IF;
    if (len == 2 && memcmp(s, "do", 2) == 0) return TOK_DO;
    if (len == 3 && memcmp(s, "int", 3) == 0) return TOK_INT;
    if (len == 3 && memcmp(s, "for", 3) == 0) return TOK_FOR;
    if (len == 4 && memcmp(s, "char", 4) == 0) return TOK_CHAR;
    if (len == 4 && memcmp(s, "void", 4) == 0) return TOK_VOID;
    if (len == 4 && memcmp(s, "else", 4) == 0) return TOK_ELSE;
    if (len == 5 && memcmp(s, "while", 5) == 0) return TOK_WHILE;
    if (len == 5 && memcmp(s, "break", 5) == 0) return TOK_BREAK;
    if (len == 6 && memcmp(s, "return", 6) == 0) return TOK_RETURN;
    if (len == 6 && memcmp(s, "sizeof", 6) == 0) return TOK_SIZEOF;
    if (len == 8 && memcmp(s, "continue", 8) == 0) return TOK_CONTINUE;
    return TOK_IDENT;
}

bool mc_lex(const char *src, TokenList *out) {
    out->tokens = NULL;
    out->count = 0;
    out->cap = 0;

    const char *p = src;
    uint32_t line = 1;

    while (*p) {
        char c = *p;
        if (c == ' ' || c == '\t' || c == '\r') { p++; continue; }
        if (c == '\n') { line++; p++; continue; }

        /* Line comment */
        if (c == '/' && p[1] == '/') {
            p += 2;
            while (*p && *p != '\n') p++;
            continue;
        }
        /* Block comment */
        if (c == '/' && p[1] == '*') {
            p += 2;
            while (*p && !(p[0] == '*' && p[1] == '/')) {
                if (*p == '\n') line++;
                p++;
            }
            if (!*p) return false;
            p += 2;
            continue;
        }

        Token t;
        memset(&t, 0, sizeof(t));
        t.start = p;
        t.line = line;

        /* Identifier / Keyword */
        if (is_alpha(c)) {
            while (is_alpha(*p) || is_digit(*p)) p++;
            t.len = (uint32_t)(p - t.start);
            t.kind = match_kw(t.start, t.len);
            tl_push(out, t);
            continue;
        }

        /* Integer literal (decimal or hex) */
        if (is_digit(c)) {
            uint32_t val = 0;
            if (c == '0' && (p[1] == 'x' || p[1] == 'X')) {
                p += 2;
                while (is_xdigit(*p)) {
                    val = (val << 4) | (uint32_t)hex_val(*p++);
                }
            } else {
                while (is_digit(*p)) {
                    val = val * 10u + (uint32_t)(*p++ - '0');
                }
            }
            t.kind = TOK_NUM;
            t.len = (uint32_t)(p - t.start);
            t.num = (int32_t)val;
            tl_push(out, t);
            continue;
        }

        /* Character literal */
        if (c == '\'') {
            p++;
            int32_t ch = 0;
            if (*p == '\\') {
                p++;
                if (*p == 'n') ch = '\n';
                else if (*p == 't') ch = '\t';
                else if (*p == '0') ch = 0;
                else ch = (unsigned char)*p;
                if (*p) p++;
            } else {
                ch = (unsigned char)*p++;
            }
            if (*p != '\'') return false;
            p++;
            t.kind = TOK_NUM;
            t.len = (uint32_t)(p - t.start);
            t.num = ch;
            tl_push(out, t);
            continue;
        }

        /* 3-char operators */
        if (p[0] == '<' && p[1] == '<' && p[2] == '=') { t.kind = TOK_SHL_EQ; t.len = 3; p += 3; tl_push(out, t); continue; }
        if (p[0] == '>' && p[1] == '>' && p[2] == '=') { t.kind = TOK_SHR_EQ; t.len = 3; p += 3; tl_push(out, t); continue; }

        /* 2-char operators */
        TokenKind k2 = TOK_EOF;
        if (p[0] == '+' && p[1] == '+') k2 = TOK_INC;
        else if (p[0] == '-' && p[1] == '-') k2 = TOK_DEC;
        else if (p[0] == '<' && p[1] == '<') k2 = TOK_SHL;
        else if (p[0] == '>' && p[1] == '>') k2 = TOK_SHR;
        else if (p[0] == '&' && p[1] == '&') k2 = TOK_ANDAND;
        else if (p[0] == '|' && p[1] == '|') k2 = TOK_OROR;
        else if (p[0] == '=' && p[1] == '=') k2 = TOK_EQ;
        else if (p[0] == '!' && p[1] == '=') k2 = TOK_NE;
        else if (p[0] == '<' && p[1] == '=') k2 = TOK_LE;
        else if (p[0] == '>' && p[1] == '=') k2 = TOK_GE;
        else if (p[0] == '+' && p[1] == '=') k2 = TOK_PLUS_EQ;
        else if (p[0] == '-' && p[1] == '=') k2 = TOK_MINUS_EQ;
        else if (p[0] == '*' && p[1] == '=') k2 = TOK_STAR_EQ;
        else if (p[0] == '/' && p[1] == '=') k2 = TOK_SLASH_EQ;
        else if (p[0] == '%' && p[1] == '=') k2 = TOK_PERCENT_EQ;
        else if (p[0] == '&' && p[1] == '=') k2 = TOK_AMP_EQ;
        else if (p[0] == '|' && p[1] == '=') k2 = TOK_PIPE_EQ;
        else if (p[0] == '^' && p[1] == '=') k2 = TOK_CARET_EQ;

        if (k2 != TOK_EOF) {
            t.kind = k2;
            t.len = 2;
            p += 2;
            tl_push(out, t);
            continue;
        }

        /* 1-char tokens */
        p++;
        t.len = 1;
        switch (c) {
            case '(': t.kind = TOK_LPAREN; break;
            case ')': t.kind = TOK_RPAREN; break;
            case '{': t.kind = TOK_LBRACE; break;
            case '}': t.kind = TOK_RBRACE; break;
            case '[': t.kind = TOK_LBRACK; break;
            case ']': t.kind = TOK_RBRACK; break;
            case ';': t.kind = TOK_SEMI; break;
            case ',': t.kind = TOK_COMMA; break;
            case '?': t.kind = TOK_QMARK; break;
            case ':': t.kind = TOK_COLON; break;
            case '+': t.kind = TOK_PLUS; break;
            case '-': t.kind = TOK_MINUS; break;
            case '*': t.kind = TOK_STAR; break;
            case '/': t.kind = TOK_SLASH; break;
            case '%': t.kind = TOK_PERCENT; break;
            case '&': t.kind = TOK_AMP; break;
            case '|': t.kind = TOK_PIPE; break;
            case '^': t.kind = TOK_CARET; break;
            case '~': t.kind = TOK_TILDE; break;
            case '!': t.kind = TOK_BANG; break;
            case '<': t.kind = TOK_LT; break;
            case '>': t.kind = TOK_GT; break;
            case '=': t.kind = TOK_ASSIGN; break;
            default: return false;
        }
        tl_push(out, t);
    }

    Token eof;
    memset(&eof, 0, sizeof(eof));
    eof.kind = TOK_EOF;
    eof.line = line;
    tl_push(out, eof);
    return true;
}
