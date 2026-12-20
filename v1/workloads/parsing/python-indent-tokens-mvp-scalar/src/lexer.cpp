#include "lexer.hpp"
#include <stdlib.h>
#include <string.h>

namespace py312 {

static bool is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static bool is_digit(char c) {
    return c >= '0' && c <= '9';
}

static bool is_alnum(char c) {
    return is_alpha(c) || is_digit(c);
}

static bool str_eq(const char *a, uint32_t len, const char *lit) {
    uint32_t n = static_cast<uint32_t>(strlen(lit));
    return len == n && memcmp(a, lit, n) == 0;
}

static TokKind classify_keyword(const char *s, uint32_t len) {
    switch (len) {
        case 2:
            if (str_eq(s, len, "if")) return TokKind::KW_IF;
            if (str_eq(s, len, "in")) return TokKind::KW_IN;
            if (str_eq(s, len, "is")) return TokKind::KW_IS;
            if (str_eq(s, len, "or")) return TokKind::KW_OR;
            if (str_eq(s, len, "as")) return TokKind::KW_AS;
            break;
        case 3:
            if (str_eq(s, len, "def")) return TokKind::KW_DEF;
            if (str_eq(s, len, "for")) return TokKind::KW_FOR;
            if (str_eq(s, len, "and")) return TokKind::KW_AND;
            if (str_eq(s, len, "not")) return TokKind::KW_NOT;
            if (str_eq(s, len, "try")) return TokKind::KW_TRY;
            break;
        case 4:
            if (str_eq(s, len, "elif")) return TokKind::KW_ELIF;
            if (str_eq(s, len, "else")) return TokKind::KW_ELSE;
            if (str_eq(s, len, "True")) return TokKind::KW_TRUE;
            if (str_eq(s, len, "None")) return TokKind::KW_NONE;
            if (str_eq(s, len, "pass")) return TokKind::KW_PASS;
            if (str_eq(s, len, "from")) return TokKind::KW_FROM;
            if (str_eq(s, len, "with")) return TokKind::KW_WITH;
            if (str_eq(s, len, "case")) return TokKind::KW_CASE;
            break;
        case 5:
            if (str_eq(s, len, "class")) return TokKind::KW_CLASS;
            if (str_eq(s, len, "while")) return TokKind::KW_WHILE;
            if (str_eq(s, len, "False")) return TokKind::KW_FALSE;
            if (str_eq(s, len, "break")) return TokKind::KW_BREAK;
            if (str_eq(s, len, "yield")) return TokKind::KW_YIELD;
            if (str_eq(s, len, "async")) return TokKind::KW_ASYNC;
            if (str_eq(s, len, "await")) return TokKind::KW_AWAIT;
            if (str_eq(s, len, "match")) return TokKind::KW_MATCH;
            break;
        case 6:
            if (str_eq(s, len, "return")) return TokKind::KW_RETURN;
            if (str_eq(s, len, "lambda")) return TokKind::KW_LAMBDA;
            if (str_eq(s, len, "import")) return TokKind::KW_IMPORT;
            if (str_eq(s, len, "except")) return TokKind::KW_EXCEPT;
            break;
        case 7:
            if (str_eq(s, len, "finally")) return TokKind::KW_FINALLY;
            break;
        case 8:
            if (str_eq(s, len, "continue")) return TokKind::KW_CONTINUE;
            break;
        default:
            break;
    }
    return TokKind::NAME;
}

void Lexer::emit(TokKind k, const char *p, uint32_t l, double nv, bool is_f) {
    if (tok_count < MAX_TOKENS) {
        tokens[tok_count++] = Token{
            k,
            {p, l},
            nv,
            is_f,
            line,
            static_cast<uint16_t>(pos - line_start)
        };
    }
}

void Lexer::handle_indentation() {
    while (pos < len) {
        uint32_t scan = pos;
        uint16_t col = 0;
        while (scan < len) {
            if (src[scan] == ' ') {
                col += 1;
                ++scan;
            } else if (src[scan] == '\t') {
                col = static_cast<uint16_t>((col + 8) & ~7u);
                ++scan;
            } else {
                break;
            }
        }
        // Blank line or comment-only line does not alter indentation
        if (scan >= len || src[scan] == '\n' || src[scan] == '\r' || src[scan] == '#') {
            pos = scan;
            if (pos < len && src[pos] == '#') {
                while (pos < len && src[pos] != '\n') ++pos;
            }
            if (pos < len && src[pos] == '\r') ++pos;
            if (pos < len && src[pos] == '\n') {
                ++pos;
                ++line;
                line_start = pos;
                continue;
            }
            pos = len;
            return;
        }
        pos = scan;
        if (paren_level == 0 && fdepth == 0) {
            uint16_t top = indent_stack[indent_depth - 1];
            if (col > top) {
                if (indent_depth < MAX_INDENT) {
                    indent_stack[indent_depth++] = col;
                }
                emit(TokKind::INDENT, src + pos, 0);
            } else if (col < top) {
                while (indent_depth > 1 && indent_stack[indent_depth - 1] > col) {
                    --indent_depth;
                    emit(TokKind::DEDENT, src + pos, 0);
                }
                if (indent_stack[indent_depth - 1] != col) {
                    ++indent_errors;
                }
            }
        }
        at_line_start = false;
        return;
    }
}

void Lexer::lex_number() {
    uint32_t start = pos;
    bool is_f = false;
    if (src[pos] == '0' && pos + 1 < len && (src[pos + 1] == 'x' || src[pos + 1] == 'X' ||
        src[pos + 1] == 'b' || src[pos + 1] == 'B' || src[pos + 1] == 'o' || src[pos + 1] == 'O')) {
        char base_ch = src[pos + 1];
        pos += 2;
        int base = (base_ch == 'x' || base_ch == 'X') ? 16 : ((base_ch == 'o' || base_ch == 'O') ? 8 : 2);
        uint64_t acc = 0;
        while (pos < len) {
            char c = src[pos];
            if (c == '_') { ++pos; continue; }
            int d = -1;
            if (c >= '0' && c <= '9') d = c - '0';
            else if (c >= 'a' && c <= 'f') d = c - 'a' + 10;
            else if (c >= 'A' && c <= 'F') d = c - 'A' + 10;
            if (d < 0 || d >= base) break;
            acc = acc * static_cast<uint64_t>(base) + static_cast<uint64_t>(d);
            ++pos;
        }
        emit(TokKind::NUMBER, src + start, pos - start, static_cast<double>(acc), false);
        return;
    }

    while (pos < len && (is_digit(src[pos]) || src[pos] == '_')) ++pos;
    if (pos < len && src[pos] == '.') {
        is_f = true;
        ++pos;
        while (pos < len && (is_digit(src[pos]) || src[pos] == '_')) ++pos;
    }
    if (pos < len && (src[pos] == 'e' || src[pos] == 'E')) {
        is_f = true;
        ++pos;
        if (pos < len && (src[pos] == '+' || src[pos] == '-')) ++pos;
        while (pos < len && (is_digit(src[pos]) || src[pos] == '_')) ++pos;
    }
    if (pos < len && (src[pos] == 'j' || src[pos] == 'J')) {
        is_f = true;
        ++pos;
    }

    char clean[64];
    uint32_t ci = 0;
    for (uint32_t i = start; i < pos && ci < 63; ++i) {
        if (src[i] != '_' && src[i] != 'j' && src[i] != 'J') clean[ci++] = src[i];
    }
    clean[ci] = '\0';
    double val = strtod(clean, nullptr);
    emit(TokKind::NUMBER, src + start, pos - start, val, is_f);
}

void Lexer::lex_normal_string(char quote, bool triple, bool raw) {
    uint32_t start = pos;
    while (pos < len) {
        char c = src[pos];
        if (!raw && c == '\\' && pos + 1 < len) {
            if (src[pos + 1] == '\n') {
                ++line;
                line_start = pos + 2;
            }
            pos += 2;
            continue;
        }
        if (c == '\n') {
            ++line;
            line_start = pos + 1;
            if (!triple) {
                ++pos;
                break;
            }
        }
        if (c == quote) {
            if (!triple) {
                ++pos;
                break;
            }
            if (pos + 2 < len && src[pos + 1] == quote && src[pos + 2] == quote) {
                pos += 3;
                break;
            }
        }
        ++pos;
    }
    emit(TokKind::STRING, src + start, pos - start);
}

void Lexer::push_fstring(char quote, bool triple, bool raw) {
    emit(TokKind::FSTRING_START, src + pos - (triple ? 3 : 1), triple ? 3 : 1);
    if (fdepth < MAX_FSTR) {
        fstack[fdepth++] = FStringFrame{quote, triple, raw, static_cast<uint16_t>(paren_level), false, 0};
    }
    lex_fstring_segment();
}

void Lexer::lex_fstring_segment() {
    if (fdepth == 0) return;
    FStringFrame &fr = fstack[fdepth - 1];
    uint32_t seg_start = pos;

    while (pos < len) {
        char c = src[pos];
        if (!fr.raw && c == '\\' && pos + 1 < len) {
            if (src[pos + 1] == '\n') {
                ++line;
                line_start = pos + 2;
            }
            pos += 2;
            continue;
        }
        if (c == '\n') {
            ++line;
            line_start = pos + 1;
            if (!fr.triple && !fr.in_format_spec) {
                ++pos;
                break;
            }
            ++pos;
            continue;
        }
        if (c == fr.quote) {
            if (!fr.triple) {
                if (pos > seg_start) emit(TokKind::FSTRING_MIDDLE, src + seg_start, pos - seg_start);
                ++pos;
                emit(TokKind::FSTRING_END, src + pos - 1, 1);
                --fdepth;
                return;
            }
            if (pos + 2 < len && src[pos + 1] == fr.quote && src[pos + 2] == fr.quote) {
                if (pos > seg_start) emit(TokKind::FSTRING_MIDDLE, src + seg_start, pos - seg_start);
                pos += 3;
                emit(TokKind::FSTRING_END, src + pos - 3, 3);
                --fdepth;
                return;
            }
            ++pos;
            continue;
        }
        if (c == '{') {
            if (!fr.in_format_spec && pos + 1 < len && src[pos + 1] == '{') {
                pos += 2;
                continue;
            }
            if (pos > seg_start) {
                emit(TokKind::FSTRING_MIDDLE, src + seg_start, pos - seg_start);
            }
            ++pos;
            emit(TokKind::LBRACE, src + pos - 1, 1);
            fr.expr_brace_depth = 1;
            ++paren_level;
            return;
        }
        if (c == '}') {
            if (!fr.in_format_spec && pos + 1 < len && src[pos + 1] == '}') {
                pos += 2;
                continue;
            }
            if (fr.in_format_spec) {
                if (pos > seg_start) emit(TokKind::FSTRING_MIDDLE, src + seg_start, pos - seg_start);
                ++pos;
                emit(TokKind::RBRACE, src + pos - 1, 1);
                fr.in_format_spec = false;
                if (paren_level > 0) --paren_level;
                seg_start = pos;
                continue;
            }
        }
        ++pos;
    }
    if (pos > seg_start) {
        emit(TokKind::FSTRING_MIDDLE, src + seg_start, pos - seg_start);
    }
    emit(TokKind::FSTRING_END, src + pos, 0);
    if (fdepth > 0) --fdepth;
}

void Lexer::lex_name_or_prefix() {
    uint32_t start = pos;
    while (pos < len && is_alnum(src[pos])) ++pos;
    uint32_t l = pos - start;

    if (l <= 2 && pos < len && (src[pos] == '"' || src[pos] == '\'')) {
        bool is_f = false, is_r = false, valid_prefix = true;
        for (uint32_t i = start; i < pos; ++i) {
            char pc = src[i];
            if (pc == 'f' || pc == 'F') is_f = true;
            else if (pc == 'r' || pc == 'R') is_r = true;
            else if (pc == 'b' || pc == 'B' || pc == 'u' || pc == 'U') {}
            else valid_prefix = false;
        }
        if (valid_prefix) {
            char q = src[pos];
            bool triple = (pos + 2 < len && src[pos + 1] == q && src[pos + 2] == q);
            pos += triple ? 3 : 1;
            if (is_f) push_fstring(q, triple, is_r);
            else lex_normal_string(q, triple, is_r);
            return;
        }
    }

    TokKind kw = classify_keyword(src + start, l);
    emit(kw, src + start, l);
}

void Lexer::lex_operator() {
    uint32_t start = pos;
    char c = src[pos++];
    char next = (pos < len) ? src[pos] : '\0';

    switch (c) {
        case '(':
            ++paren_level;
            emit(TokKind::LPAR, src + start, 1);
            return;
        case ')':
            if (paren_level > 0) --paren_level;
            emit(TokKind::RPAR, src + start, 1);
            return;
        case '[':
            ++paren_level;
            emit(TokKind::LSQB, src + start, 1);
            return;
        case ']':
            if (paren_level > 0) --paren_level;
            emit(TokKind::RSQB, src + start, 1);
            return;
        case '{':
            ++paren_level;
            if (fdepth > 0 && fstack[fdepth - 1].expr_brace_depth > 0) {
                ++fstack[fdepth - 1].expr_brace_depth;
            }
            emit(TokKind::LBRACE, src + start, 1);
            return;
        case '}':
            if (paren_level > 0) --paren_level;
            emit(TokKind::RBRACE, src + start, 1);
            if (fdepth > 0 && fstack[fdepth - 1].expr_brace_depth > 0) {
                --fstack[fdepth - 1].expr_brace_depth;
                if (fstack[fdepth - 1].expr_brace_depth == 0) {
                    fstack[fdepth - 1].in_format_spec = false;
                    lex_fstring_segment();
                }
            }
            return;
        case ':':
            if (next == '=') {
                ++pos;
                emit(TokKind::WALRUS, src + start, 2);
                return;
            }
            emit(TokKind::COLON, src + start, 1);
            if (fdepth > 0 && fstack[fdepth - 1].expr_brace_depth == 1 && !fstack[fdepth - 1].in_format_spec) {
                fstack[fdepth - 1].in_format_spec = true;
                fstack[fdepth - 1].expr_brace_depth = 0;
                lex_fstring_segment();
            }
            return;
        case ',': emit(TokKind::COMMA, src + start, 1); return;
        case ';': emit(TokKind::SEMI, src + start, 1); return;
        case '~': emit(TokKind::TILDE, src + start, 1); return;
        case '@':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::AT, src + start, 1);
            return;
        case '.':
            if (pos + 1 < len && src[pos] == '.' && src[pos + 1] == '.') {
                pos += 2;
                emit(TokKind::ELLIPSIS, src + start, 3);
                return;
            }
            emit(TokKind::DOT, src + start, 1);
            return;
        case '=':
            if (next == '=') { ++pos; emit(TokKind::EQEQUAL, src + start, 2); return; }
            emit(TokKind::ASSIGN, src + start, 1);
            return;
        case '!':
            if (next == '=') { ++pos; emit(TokKind::NOTEQUAL, src + start, 2); return; }
            emit(TokKind::BANG, src + start, 1);
            return;
        case '+':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::PLUS, src + start, 1);
            return;
        case '-':
            if (next == '>') { ++pos; emit(TokKind::ARROW, src + start, 2); return; }
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::MINUS, src + start, 1);
            return;
        case '*':
            if (next == '*') {
                ++pos;
                if (pos < len && src[pos] == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 3); return; }
                emit(TokKind::DOUBLESTAR, src + start, 2);
                return;
            }
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::STAR, src + start, 1);
            return;
        case '/':
            if (next == '/') {
                ++pos;
                if (pos < len && src[pos] == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 3); return; }
                emit(TokKind::DOUBLESLASH, src + start, 2);
                return;
            }
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::SLASH, src + start, 1);
            return;
        case '%':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::PERCENT, src + start, 1);
            return;
        case '&':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::AMPER, src + start, 1);
            return;
        case '|':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::VBAR, src + start, 1);
            return;
        case '^':
            if (next == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 2); return; }
            emit(TokKind::CIRCUMFLEX, src + start, 1);
            return;
        case '<':
            if (next == '<') {
                ++pos;
                if (pos < len && src[pos] == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 3); return; }
                emit(TokKind::LSHIFT, src + start, 2);
                return;
            }
            if (next == '=') { ++pos; emit(TokKind::LESSEQUAL, src + start, 2); return; }
            emit(TokKind::LESS, src + start, 1);
            return;
        case '>':
            if (next == '>') {
                ++pos;
                if (pos < len && src[pos] == '=') { ++pos; emit(TokKind::AUG_OP, src + start, 3); return; }
                emit(TokKind::RSHIFT, src + start, 2);
                return;
            }
            if (next == '=') { ++pos; emit(TokKind::GREATEREQUAL, src + start, 2); return; }
            emit(TokKind::GREATER, src + start, 1);
            return;
        default:
            emit(TokKind::ERROR, src + start, 1);
            return;
    }
}

void Lexer::tokenize(const char *input, uint32_t input_len, Token *out_buf) {
    src = input;
    len = input_len;
    pos = 0;
    line = 1;
    line_start = 0;
    indent_depth = 1;
    indent_stack[0] = 0;
    paren_level = 0;
    at_line_start = true;
    indent_errors = 0;
    fdepth = 0;
    tokens = out_buf;
    tok_count = 0;

    while (pos < len) {
        if (at_line_start) {
            handle_indentation();
            if (pos >= len) break;
        }

        char c = src[pos];
        if (c == ' ' || c == '\t') {
            ++pos;
            continue;
        }
        if (c == '\\' && pos + 1 < len && (src[pos + 1] == '\n' || src[pos + 1] == '\r')) {
            pos += 2;
            if (src[pos - 1] == '\r' && pos < len && src[pos] == '\n') ++pos;
            ++line;
            line_start = pos;
            continue;
        }
        if (c == '#') {
            while (pos < len && src[pos] != '\n') ++pos;
            continue;
        }
        if (c == '\r' || c == '\n') {
            if (c == '\r' && pos + 1 < len && src[pos + 1] == '\n') ++pos;
            if (paren_level == 0 && fdepth == 0) {
                emit(TokKind::NEWLINE, src + pos, 1);
                at_line_start = true;
            }
            ++pos;
            ++line;
            line_start = pos;
            continue;
        }
        if (c == '"' || c == '\'') {
            bool triple = (pos + 2 < len && src[pos + 1] == c && src[pos + 2] == c);
            pos += triple ? 3 : 1;
            lex_normal_string(c, triple, false);
            continue;
        }
        if (is_digit(c) || (c == '.' && pos + 1 < len && is_digit(src[pos + 1]))) {
            lex_number();
            continue;
        }
        if (is_alpha(c)) {
            lex_name_or_prefix();
            continue;
        }
        lex_operator();
    }

    if (tok_count > 0 && tokens[tok_count - 1].kind != TokKind::NEWLINE &&
        tokens[tok_count - 1].kind != TokKind::DEDENT) {
        emit(TokKind::NEWLINE, src + len, 0);
    }
    while (indent_depth > 1) {
        --indent_depth;
        emit(TokKind::DEDENT, src + len, 0);
    }
    emit(TokKind::EOF_TOK, src + len, 0);
}

} // namespace py312
