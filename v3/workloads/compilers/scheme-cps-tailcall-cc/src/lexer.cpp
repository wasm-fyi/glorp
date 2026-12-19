#include "sexpr.hpp"

namespace scm {

static bool is_delim(char c) {
    return c == '\0' || c == ' ' || c == '\t' || c == '\n' || c == '\r' ||
           c == '(' || c == ')' || c == ';';
}

Vec<Token> lex_scheme(const char *src, SymTable &syms) {
    Vec<Token> out;
    uint32_t i = 0;

    while (src[i] != '\0') {
        char c = src[i];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
            i++;
            continue;
        }
        if (c == ';') {
            while (src[i] != '\0' && src[i] != '\n') i++;
            continue;
        }
        uint32_t start = i;
        if (c == '(') {
            out.push(Token{TokKind::LParen, 0, INVALID_SYM, start});
            i++;
            continue;
        }
        if (c == ')') {
            out.push(Token{TokKind::RParen, 0, INVALID_SYM, start});
            i++;
            continue;
        }
        if (c == '\'') {
            out.push(Token{TokKind::Quote, 0, INVALID_SYM, start});
            i++;
            continue;
        }
        if (c == '.' && is_delim(src[i + 1])) {
            out.push(Token{TokKind::Dot, 0, INVALID_SYM, start});
            i++;
            continue;
        }
        if (c == '#') {
            i++;
            if (src[i] == 't' || src[i] == 'T') {
                out.push(Token{TokKind::Bool, 1, INVALID_SYM, start});
                i++;
                continue;
            }
            if (src[i] == 'f' || src[i] == 'F') {
                out.push(Token{TokKind::Bool, 0, INVALID_SYM, start});
                i++;
                continue;
            }
            __builtin_trap();
        }

        // Scan atom until delimiter
        uint32_t end = i;
        while (!is_delim(src[end])) end++;
        uint32_t len = end - i;

        // Check if integer literal: optional leading '-' followed by digits
        bool is_int = false;
        uint32_t dpos = i;
        bool neg = false;
        if (src[dpos] == '-' && len > 1) {
            neg = true;
            dpos++;
        }
        if (dpos < end) {
            is_int = true;
            for (uint32_t k = dpos; k < end; k++) {
                if (src[k] < '0' || src[k] > '9') {
                    is_int = false;
                    break;
                }
            }
        }

        if (is_int) {
            int32_t v = 0;
            for (uint32_t k = dpos; k < end; k++) {
                v = v * 10 + (src[k] - '0');
            }
            if (neg) v = -v;
            out.push(Token{TokKind::Int, v, INVALID_SYM, start});
        } else {
            SymId sym = syms.intern(src + i, len);
            out.push(Token{TokKind::Sym, 0, sym, start});
        }
        i = end;
    }

    out.push(Token{TokKind::Eof, 0, INVALID_SYM, i});
    return out;
}

} // namespace scm
