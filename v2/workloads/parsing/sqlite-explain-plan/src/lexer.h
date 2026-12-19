#pragma once

#include "ddl_ast.h"
#include <stdint.h>

typedef enum {
    STK_EOF = 0,
    STK_ERROR,
    STK_IDENT,
    STK_NUMBER,
    STK_STRING,
    STK_LPAREN,
    STK_RPAREN,
    STK_COMMA,
    STK_SEMI,
    STK_DOT,
    STK_STAR,
    STK_EQ,
    STK_NEQ,
    STK_LT,
    STK_LE,
    STK_GT,
    STK_GE,
    STK_PLUS,
    STK_MINUS,
    STK_SLASH,
} SqlTokKind;

typedef struct {
    SqlTokKind kind;
    SqlStr text;
} SqlToken;

typedef struct {
    const char *src;
    uint32_t len;
    uint32_t pos;
} SqlLexer;

void sql_lexer_init(SqlLexer *lex, const char *src, uint32_t len);
SqlToken sql_lexer_next(SqlLexer *lex);
bool sql_str_eq_ci(SqlStr s, const char *lit);
bool sql_str_contains_ci(SqlStr hay, const char *needle);
