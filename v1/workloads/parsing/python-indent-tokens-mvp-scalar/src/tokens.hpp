#pragma once

#include <stdint.h>

namespace py312 {

enum class TokKind : uint16_t {
    EOF_TOK = 0,
    ERROR,
    NEWLINE,
    INDENT,
    DEDENT,
    NAME,
    NUMBER,
    STRING,

    // PEP 701 F-String tokens
    FSTRING_START,
    FSTRING_MIDDLE,
    FSTRING_END,

    // Delimiters
    LPAR, RPAR,
    LSQB, RSQB,
    LBRACE, RBRACE,
    COLON, COMMA, SEMI, DOT, ELLIPSIS, AT,

    // Operators
    ASSIGN, WALRUS, ARROW,
    PLUS, MINUS, STAR, DOUBLESTAR, SLASH, DOUBLESLASH, PERCENT,
    AMPER, VBAR, CIRCUMFLEX, TILDE, LSHIFT, RSHIFT,
    EQEQUAL, NOTEQUAL, LESS, LESSEQUAL, GREATER, GREATEREQUAL,
    AUG_OP, // +=, -=, *=, etc.
    BANG,

    // Keywords
    KW_DEF, KW_CLASS, KW_IF, KW_ELIF, KW_ELSE,
    KW_FOR, KW_IN, KW_WHILE, KW_RETURN, KW_YIELD,
    KW_AND, KW_OR, KW_NOT, KW_IS, KW_LAMBDA,
    KW_TRUE, KW_FALSE, KW_NONE, KW_PASS, KW_BREAK, KW_CONTINUE,
    KW_IMPORT, KW_FROM, KW_AS, KW_WITH, KW_TRY, KW_EXCEPT, KW_FINALLY,
    KW_ASYNC, KW_AWAIT, KW_MATCH, KW_CASE,
};

struct StrRef {
    const char *ptr = nullptr;
    uint32_t len = 0;
};

struct Token {
    TokKind kind = TokKind::EOF_TOK;
    StrRef text{};
    double num_val = 0.0;
    bool is_float = false;
    uint32_t line = 1;
    uint16_t col = 0;
};

} // namespace py312
