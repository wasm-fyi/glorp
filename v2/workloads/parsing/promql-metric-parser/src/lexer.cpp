#include "lexer.hpp"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

namespace promql {

Lexer::Lexer(const char *src, uint32_t len, AstArena *arena)
    : src_(src), len_(len), pos_(0), arena_(arena) {}

bool Lexer::is_ident_start(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

bool Lexer::is_ident_char(char c) {
    return is_ident_start(c) || (c >= '0' && c <= '9');
}

bool Lexer::is_metric_char(char c) {
    return is_ident_char(c) || c == ':';
}

void Lexer::skip_ws_and_comments() {
    const v128_t sp = wasm_i8x16_splat(' ');
    const v128_t tab = wasm_i8x16_splat('\t');
    const v128_t lf = wasm_i8x16_splat('\n');
    const v128_t cr = wasm_i8x16_splat('\r');
    const v128_t hash = wasm_i8x16_splat('#');

    while (pos_ < len_) {
        while (pos_ + 16 <= len_) {
            v128_t v = wasm_v128_load(src_ + pos_);
            v128_t ws = wasm_v128_or(
                wasm_v128_or(wasm_i8x16_eq(v, sp), wasm_i8x16_eq(v, tab)),
                wasm_v128_or(wasm_i8x16_eq(v, lf), wasm_i8x16_eq(v, cr)));
            int32_t mask = wasm_i8x16_bitmask(ws);
            if (mask == 0xffff) {
                pos_ += 16;
                continue;
            }
            if ((mask & 1) == 0) break;
            uint32_t run = static_cast<uint32_t>(__builtin_ctz(~static_cast<uint32_t>(mask)));
            pos_ += run;
            break;
        }
        while (pos_ < len_ && (src_[pos_] == ' ' || src_[pos_] == '\t' || src_[pos_] == '\n' || src_[pos_] == '\r')) {
            ++pos_;
        }
        if (pos_ < len_ && src_[pos_] == '#') {
            ++pos_;
            while (pos_ + 16 <= len_) {
                v128_t v = wasm_v128_load(src_ + pos_);
                int32_t nl_mask = wasm_i8x16_bitmask(wasm_i8x16_eq(v, lf));
                if (nl_mask != 0) {
                    pos_ += static_cast<uint32_t>(__builtin_ctz(static_cast<uint32_t>(nl_mask))) + 1;
                    goto next_ws;
                }
                pos_ += 16;
            }
            while (pos_ < len_ && src_[pos_] != '\n') ++pos_;
            if (pos_ < len_) ++pos_;
        next_ws:
            (void)hash;
            continue;
        }
        break;
    }
}

Token Lexer::lex_string(char quote) {
    uint32_t start = ++pos_;
    char *tmp = arena_->alloc_array<char>(len_ - start + 1);
    uint32_t out_len = 0;

    while (pos_ < len_) {
        char c = src_[pos_++];
        if (c == quote) {
            tmp[out_len] = '\0';
            return Token{TokKind::STRING, {tmp, out_len}, 0.0, 0};
        }
        if (c == '\\' && quote != '`' && pos_ < len_) {
            char esc = src_[pos_++];
            switch (esc) {
                case 'n': tmp[out_len++] = '\n'; break;
                case 't': tmp[out_len++] = '\t'; break;
                case 'r': tmp[out_len++] = '\r'; break;
                case '\\': tmp[out_len++] = '\\'; break;
                case '"': tmp[out_len++] = '"'; break;
                case '\'': tmp[out_len++] = '\''; break;
                default: tmp[out_len++] = esc; break;
            }
        } else {
            tmp[out_len++] = c;
        }
    }
    return Token{TokKind::ERROR, {src_ + start, pos_ - start}, 0.0, 0};
}

static int64_t unit_multiplier_ms(const char *u, uint32_t ulen) {
    if (ulen == 2 && u[0] == 'm' && u[1] == 's') return 1LL;
    if (ulen == 1) {
        switch (u[0]) {
            case 's': return 1000LL;
            case 'm': return 60LL * 1000LL;
            case 'h': return 3600LL * 1000LL;
            case 'd': return 86400LL * 1000LL;
            case 'w': return 7LL * 86400LL * 1000LL;
            case 'y': return 365LL * 86400LL * 1000LL;
            default: return 0;
        }
    }
    return 0;
}

Token Lexer::lex_number_or_duration() {
    uint32_t start = pos_;
    if (src_[pos_] == '0' && pos_ + 1 < len_ && (src_[pos_ + 1] == 'x' || src_[pos_ + 1] == 'X')) {
        pos_ += 2;
        uint32_t hex_start = pos_;
        while (pos_ < len_ && ((src_[pos_] >= '0' && src_[pos_] <= '9') ||
                               (src_[pos_] >= 'a' && src_[pos_] <= 'f') ||
                               (src_[pos_] >= 'A' && src_[pos_] <= 'F'))) {
            ++pos_;
        }
        if (pos_ == hex_start) return Token{TokKind::ERROR, {src_ + start, pos_ - start}, 0.0, 0};
        char *buf = arena_->copy_str(src_ + start, pos_ - start);
        double v = static_cast<double>(strtoul(buf, nullptr, 16));
        return Token{TokKind::NUMBER, {src_ + start, pos_ - start}, v, 0};
    }

    // Try compound duration first (e.g. 1h30m, 5m, 250ms)
    uint32_t p = pos_;
    int64_t total_ms = 0;
    bool is_duration = false;
    while (p < len_ && src_[p] >= '0' && src_[p] <= '9') {
        uint64_t seg = 0;
        while (p < len_ && src_[p] >= '0' && src_[p] <= '9') {
            seg = seg * 10 + static_cast<uint64_t>(src_[p] - '0');
            ++p;
        }
        if (p < len_ && (src_[p] == 'm' || src_[p] == 's' || src_[p] == 'h' ||
                         src_[p] == 'd' || src_[p] == 'w' || src_[p] == 'y')) {
            uint32_t ustart = p;
            if (p + 1 < len_ && src_[p] == 'm' && src_[p + 1] == 's') {
                p += 2;
            } else {
                p += 1;
            }
            int64_t mult = unit_multiplier_ms(src_ + ustart, p - ustart);
            if (mult == 0) {
                is_duration = false;
                break;
            }
            total_ms += static_cast<int64_t>(seg) * mult;
            is_duration = true;
        } else {
            is_duration = false;
            break;
        }
    }
    if (is_duration && (p == len_ || !is_ident_char(src_[p]))) {
        pos_ = p;
        return Token{TokKind::DURATION, {src_ + start, pos_ - start}, static_cast<double>(total_ms), total_ms};
    }

    while (pos_ < len_ && ((src_[pos_] >= '0' && src_[pos_] <= '9') || src_[pos_] == '_')) ++pos_;
    if (pos_ < len_ && src_[pos_] == '.') {
        ++pos_;
        while (pos_ < len_ && ((src_[pos_] >= '0' && src_[pos_] <= '9') || src_[pos_] == '_')) ++pos_;
    }
    if (pos_ < len_ && (src_[pos_] == 'e' || src_[pos_] == 'E')) {
        ++pos_;
        if (pos_ < len_ && (src_[pos_] == '+' || src_[pos_] == '-')) ++pos_;
        while (pos_ < len_ && src_[pos_] >= '0' && src_[pos_] <= '9') ++pos_;
    }

    char *buf = arena_->copy_str(src_ + start, pos_ - start);
    double val = strtod(buf, nullptr);
    return Token{TokKind::NUMBER, {src_ + start, pos_ - start}, val, 0};
}

static bool eq_ci(const char *a, uint32_t len, const char *lit) {
    uint32_t n = static_cast<uint32_t>(strlen(lit));
    if (len != n) return false;
    for (uint32_t i = 0; i < len; ++i) {
        char ca = a[i];
        if (ca >= 'A' && ca <= 'Z') ca = static_cast<char>(ca + 32);
        if (ca != lit[i]) return false;
    }
    return true;
}

Token Lexer::lex_ident() {
    uint32_t start = pos_;
    bool has_colon = false;
    while (pos_ < len_ && is_metric_char(src_[pos_])) {
        if (src_[pos_] == ':') has_colon = true;
        ++pos_;
    }
    uint32_t slen = pos_ - start;
    const char *s = src_ + start;
    if (!has_colon) {
        if (eq_ci(s, slen, "and")) return Token{TokKind::KW_AND, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "or")) return Token{TokKind::KW_OR, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "unless")) return Token{TokKind::KW_UNLESS, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "by")) return Token{TokKind::KW_BY, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "without")) return Token{TokKind::KW_WITHOUT, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "on")) return Token{TokKind::KW_ON, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "ignoring")) return Token{TokKind::KW_IGNORING, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "group_left")) return Token{TokKind::KW_GROUP_LEFT, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "group_right")) return Token{TokKind::KW_GROUP_RIGHT, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "offset")) return Token{TokKind::KW_OFFSET, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "bool")) return Token{TokKind::KW_BOOL, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "atan2")) return Token{TokKind::KW_ATAN2, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "start")) return Token{TokKind::KW_START, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "end")) return Token{TokKind::KW_END, {s, slen}, 0.0, 0};
        if (eq_ci(s, slen, "inf")) return Token{TokKind::NUMBER, {s, slen}, 1e308, 0};
        return Token{TokKind::IDENT, {s, slen}, 0.0, 0};
    }
    return Token{TokKind::METRIC_IDENT, {s, slen}, 0.0, 0};
}

Token Lexer::next() {
    skip_ws_and_comments();
    if (pos_ >= len_) return Token{TokKind::EOF_TOK, {src_ + pos_, 0}, 0.0, 0};

    char c = src_[pos_];
    if (c == '"' || c == '\'' || c == '`') return lex_string(c);
    if ((c >= '0' && c <= '9') || (c == '.' && pos_ + 1 < len_ && src_[pos_ + 1] >= '0' && src_[pos_ + 1] <= '9')) {
        return lex_number_or_duration();
    }
    if (is_ident_start(c) || c == ':') return lex_ident();

    uint32_t start = pos_++;
    switch (c) {
        case '(': return Token{TokKind::LPAREN, {src_ + start, 1}, 0.0, 0};
        case ')': return Token{TokKind::RPAREN, {src_ + start, 1}, 0.0, 0};
        case '{': return Token{TokKind::LBRACE, {src_ + start, 1}, 0.0, 0};
        case '}': return Token{TokKind::RBRACE, {src_ + start, 1}, 0.0, 0};
        case '[': return Token{TokKind::LBRACKET, {src_ + start, 1}, 0.0, 0};
        case ']': return Token{TokKind::RBRACKET, {src_ + start, 1}, 0.0, 0};
        case ',': return Token{TokKind::COMMA, {src_ + start, 1}, 0.0, 0};
        case ':': return Token{TokKind::COLON, {src_ + start, 1}, 0.0, 0};
        case '@': return Token{TokKind::AT, {src_ + start, 1}, 0.0, 0};
        case '+': return Token{TokKind::ADD, {src_ + start, 1}, 0.0, 0};
        case '-': return Token{TokKind::SUB, {src_ + start, 1}, 0.0, 0};
        case '*': return Token{TokKind::MUL, {src_ + start, 1}, 0.0, 0};
        case '/': return Token{TokKind::DIV, {src_ + start, 1}, 0.0, 0};
        case '%': return Token{TokKind::MOD, {src_ + start, 1}, 0.0, 0};
        case '^': return Token{TokKind::POW, {src_ + start, 1}, 0.0, 0};
        case '=':
            if (pos_ < len_ && src_[pos_] == '=') { ++pos_; return Token{TokKind::EQL, {src_ + start, 2}, 0.0, 0}; }
            if (pos_ < len_ && src_[pos_] == '~') { ++pos_; return Token{TokKind::EQL_REGEX, {src_ + start, 2}, 0.0, 0}; }
            return Token{TokKind::ASSIGN, {src_ + start, 1}, 0.0, 0};
        case '!':
            if (pos_ < len_ && src_[pos_] == '=') { ++pos_; return Token{TokKind::NEQ, {src_ + start, 2}, 0.0, 0}; }
            if (pos_ < len_ && src_[pos_] == '~') { ++pos_; return Token{TokKind::NEQ_REGEX, {src_ + start, 2}, 0.0, 0}; }
            break;
        case '<':
            if (pos_ < len_ && src_[pos_] == '=') { ++pos_; return Token{TokKind::LTE, {src_ + start, 2}, 0.0, 0}; }
            return Token{TokKind::LT, {src_ + start, 1}, 0.0, 0};
        case '>':
            if (pos_ < len_ && src_[pos_] == '=') { ++pos_; return Token{TokKind::GTE, {src_ + start, 2}, 0.0, 0}; }
            return Token{TokKind::GT, {src_ + start, 1}, 0.0, 0};
        default: break;
    }
    return Token{TokKind::ERROR, {src_ + start, 1}, 0.0, 0};
}

} // namespace promql
