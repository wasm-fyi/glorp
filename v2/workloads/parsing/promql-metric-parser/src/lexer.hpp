#pragma once

#include "ast.hpp"
#include <stdint.h>

namespace promql {

enum class TokKind : uint16_t {
    EOF_TOK = 0,
    ERROR,
    IDENT,
    METRIC_IDENT,
    NUMBER,
    DURATION,
    STRING,

    // Operators / Punctuators
    LPAREN, RPAREN,
    LBRACE, RBRACE,
    LBRACKET, RBRACKET,
    COMMA, COLON, AT,

    ADD, SUB, MUL, DIV, MOD, POW,
    EQL, NEQ, LTE, LT, GTE, GT,
    EQL_REGEX, NEQ_REGEX, ASSIGN,

    // Keywords
    KW_AND, KW_OR, KW_UNLESS,
    KW_BY, KW_WITHOUT,
    KW_ON, KW_IGNORING,
    KW_GROUP_LEFT, KW_GROUP_RIGHT,
    KW_OFFSET, KW_BOOL, KW_ATAN2,
    KW_START, KW_END,
};

struct Token {
    TokKind kind = TokKind::EOF_TOK;
    StrSpan text{};
    double num_val = 0.0;
    int64_t duration_ms = 0;
};

class Lexer {
public:
    Lexer(const char *src, uint32_t len, AstArena *arena);

    Token next();
    const char *src() const { return src_; }

private:
    const char *src_;
    uint32_t len_;
    uint32_t pos_;
    AstArena *arena_;

    void skip_ws_and_comments();
    Token lex_string(char quote);
    Token lex_number_or_duration();
    Token lex_ident();
    static bool is_ident_start(char c);
    static bool is_ident_char(char c);
    static bool is_metric_char(char c);
};

} // namespace promql
