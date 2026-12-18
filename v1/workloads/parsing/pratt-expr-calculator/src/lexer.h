#ifndef LEXER_H
#define LEXER_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    TOK_EOF = 0,
    TOK_INT,
    TOK_IDENT,
    TOK_LPAREN,
    TOK_RPAREN,
    TOK_LBRACKET,
    TOK_RBRACKET,
    TOK_COMMA,
    TOK_SEMI,
    TOK_QUESTION,
    TOK_COLON,
    TOK_ASSIGN,
    TOK_OROR,
    TOK_ANDAND,
    TOK_PIPE,
    TOK_CARET,
    TOK_AMP,
    TOK_EQEQ,
    TOK_NE,
    TOK_LT,
    TOK_LE,
    TOK_GT,
    TOK_GE,
    TOK_SHL,
    TOK_SHR,
    TOK_PLUS,
    TOK_MINUS,
    TOK_STAR,
    TOK_SLASH,
    TOK_PERCENT,
    TOK_POW,       /* ** */
    TOK_BANG,
    TOK_TILDE,
    TOK_PLUSPLUS,  /* ++ */
    TOK_MINUSMINUS,/* -- */
    TOK_COUNT,
    TOK_ERR = TOK_COUNT
} TokenKind;

typedef struct {
    TokenKind kind;
    int64_t int_val;
    uint32_t ident_hash;
    const char *start;
    uint16_t len;
} Token;

typedef struct {
    Token *tokens;
    size_t count;
    size_t pos;
    uint32_t lex_errors;
} TokenStream;

void lex_dsl(const char *src, TokenStream *out);

#endif
