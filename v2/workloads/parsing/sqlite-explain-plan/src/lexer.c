#include "lexer.h"
#include <string.h>
#include <wasm_simd128.h>

void sql_lexer_init(SqlLexer *lex, const char *src, uint32_t len) {
    lex->src = src;
    lex->len = len;
    lex->pos = 0;
}

static bool is_ident_start(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static bool is_ident_char(char c) {
    return is_ident_start(c) || (c >= '0' && c <= '9');
}

static void skip_ws_and_comments(SqlLexer *lex) {
    const v128_t sp = wasm_i8x16_splat(' ');
    const v128_t tab = wasm_i8x16_splat('\t');
    const v128_t lf = wasm_i8x16_splat('\n');
    const v128_t cr = wasm_i8x16_splat('\r');

    while (lex->pos < lex->len) {
        while (lex->pos + 16 <= lex->len) {
            v128_t v = wasm_v128_load(lex->src + lex->pos);
            v128_t ws = wasm_v128_or(
                wasm_v128_or(wasm_i8x16_eq(v, sp), wasm_i8x16_eq(v, tab)),
                wasm_v128_or(wasm_i8x16_eq(v, lf), wasm_i8x16_eq(v, cr)));
            int32_t mask = wasm_i8x16_bitmask(ws);
            if (mask == 0xffff) {
                lex->pos += 16;
                continue;
            }
            if ((mask & 1) == 0) break;
            lex->pos += (uint32_t)__builtin_ctz(~(uint32_t)mask);
            break;
        }
        while (lex->pos < lex->len &&
               (lex->src[lex->pos] == ' ' || lex->src[lex->pos] == '\t' ||
                lex->src[lex->pos] == '\n' || lex->src[lex->pos] == '\r')) {
            lex->pos++;
        }
        if (lex->pos + 1 < lex->len && lex->src[lex->pos] == '-' && lex->src[lex->pos + 1] == '-') {
            lex->pos += 2;
            while (lex->pos < lex->len && lex->src[lex->pos] != '\n') lex->pos++;
            continue;
        }
        if (lex->pos + 1 < lex->len && lex->src[lex->pos] == '/' && lex->src[lex->pos + 1] == '*') {
            lex->pos += 2;
            while (lex->pos + 1 < lex->len &&
                   !(lex->src[lex->pos] == '*' && lex->src[lex->pos + 1] == '/')) {
                lex->pos++;
            }
            lex->pos = (lex->pos + 1 < lex->len) ? lex->pos + 2 : lex->len;
            continue;
        }
        break;
    }
}

SqlToken sql_lexer_next(SqlLexer *lex) {
    skip_ws_and_comments(lex);
    if (lex->pos >= lex->len) {
        return (SqlToken){STK_EOF, {lex->src + lex->pos, 0}};
    }
    char c = lex->src[lex->pos];

    // Quoted identifiers: "...", [...], `...`
    if (c == '"' || c == '[' || c == '`') {
        char close = (c == '[') ? ']' : c;
        lex->pos++;
        uint32_t start = lex->pos;
        while (lex->pos < lex->len && lex->src[lex->pos] != close) lex->pos++;
        uint32_t slen = lex->pos - start;
        if (lex->pos < lex->len) lex->pos++;
        return (SqlToken){STK_IDENT, {lex->src + start, slen}};
    }

    // String literal '...'
    if (c == '\'') {
        lex->pos++;
        uint32_t start = lex->pos;
        while (lex->pos < lex->len) {
            if (lex->src[lex->pos] == '\'') {
                if (lex->pos + 1 < lex->len && lex->src[lex->pos + 1] == '\'') {
                    lex->pos += 2;
                    continue;
                }
                break;
            }
            lex->pos++;
        }
        uint32_t slen = lex->pos - start;
        if (lex->pos < lex->len) lex->pos++;
        return (SqlToken){STK_STRING, {lex->src + start, slen}};
    }

    // Number
    if (c >= '0' && c <= '9') {
        uint32_t start = lex->pos;
        while (lex->pos < lex->len && ((lex->src[lex->pos] >= '0' && lex->src[lex->pos] <= '9') ||
                                       lex->src[lex->pos] == '.' || lex->src[lex->pos] == 'x' ||
                                       (lex->src[lex->pos] >= 'a' && lex->src[lex->pos] <= 'f') ||
                                       (lex->src[lex->pos] >= 'A' && lex->src[lex->pos] <= 'F'))) {
            lex->pos++;
        }
        return (SqlToken){STK_NUMBER, {lex->src + start, lex->pos - start}};
    }

    if (is_ident_start(c)) {
        uint32_t start = lex->pos++;
        while (lex->pos < lex->len && is_ident_char(lex->src[lex->pos])) lex->pos++;
        return (SqlToken){STK_IDENT, {lex->src + start, lex->pos - start}};
    }

    uint32_t start = lex->pos++;
    switch (c) {
        case '(': return (SqlToken){STK_LPAREN, {lex->src + start, 1}};
        case ')': return (SqlToken){STK_RPAREN, {lex->src + start, 1}};
        case ',': return (SqlToken){STK_COMMA, {lex->src + start, 1}};
        case ';': return (SqlToken){STK_SEMI, {lex->src + start, 1}};
        case '.': return (SqlToken){STK_DOT, {lex->src + start, 1}};
        case '*': return (SqlToken){STK_STAR, {lex->src + start, 1}};
        case '+': return (SqlToken){STK_PLUS, {lex->src + start, 1}};
        case '-': return (SqlToken){STK_MINUS, {lex->src + start, 1}};
        case '/': return (SqlToken){STK_SLASH, {lex->src + start, 1}};
        case '=':
            if (lex->pos < lex->len && lex->src[lex->pos] == '=') lex->pos++;
            return (SqlToken){STK_EQ, {lex->src + start, lex->pos - start}};
        case '!':
            if (lex->pos < lex->len && lex->src[lex->pos] == '=') {
                lex->pos++;
                return (SqlToken){STK_NEQ, {lex->src + start, 2}};
            }
            break;
        case '<':
            if (lex->pos < lex->len && lex->src[lex->pos] == '=') {
                lex->pos++;
                return (SqlToken){STK_LE, {lex->src + start, 2}};
            }
            if (lex->pos < lex->len && lex->src[lex->pos] == '>') {
                lex->pos++;
                return (SqlToken){STK_NEQ, {lex->src + start, 2}};
            }
            return (SqlToken){STK_LT, {lex->src + start, 1}};
        case '>':
            if (lex->pos < lex->len && lex->src[lex->pos] == '=') {
                lex->pos++;
                return (SqlToken){STK_GE, {lex->src + start, 2}};
            }
            return (SqlToken){STK_GT, {lex->src + start, 1}};
        default: break;
    }
    return (SqlToken){STK_ERROR, {lex->src + start, 1}};
}

bool sql_str_eq_ci(SqlStr s, const char *lit) {
    uint32_t n = (uint32_t)strlen(lit);
    if (s.len != n) return false;
    for (uint32_t i = 0; i < n; i++) {
        char a = s.ptr[i];
        char b = lit[i];
        if (a >= 'a' && a <= 'z') a = (char)(a - 32);
        if (b >= 'a' && b <= 'z') b = (char)(b - 32);
        if (a != b) return false;
    }
    return true;
}

bool sql_str_contains_ci(SqlStr hay, const char *needle) {
    uint32_t nlen = (uint32_t)strlen(needle);
    if (nlen == 0) return true;
    if (hay.len < nlen) return false;
    for (uint32_t i = 0; i <= hay.len - nlen; i++) {
        bool ok = true;
        for (uint32_t j = 0; j < nlen; j++) {
            char a = hay.ptr[i + j];
            char b = needle[j];
            if (a >= 'a' && a <= 'z') a = (char)(a - 32);
            if (b >= 'a' && b <= 'z') b = (char)(b - 32);
            if (a != b) { ok = false; break; }
        }
        if (ok) return true;
    }
    return false;
}
