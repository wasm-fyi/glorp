#ifndef PRATT_H
#define PRATT_H

#include "lexer.h"

typedef enum {
    AST_INT = 1,
    AST_IDENT,
    AST_ARRAY_LIT,
    AST_UNARY,
    AST_POSTFIX,
    AST_BINARY,
    AST_TERNARY,
    AST_CALL,
    AST_INDEX,
    AST_ASSIGN
} AstKind;

typedef struct AstNode AstNode;
struct AstNode {
    AstKind kind;
    TokenKind op;
    int64_t val;
    uint32_t ident_hash;
    AstNode *left;
    AstNode *right;
    AstNode *extra;   /* ternary else-branch */
    AstNode **items;  /* call args or array literal elements */
    uint16_t item_count;
};

typedef struct {
    TokenStream *ts;
    uint32_t parse_errors;
    uint32_t node_count;
} PrattParser;

AstNode *pratt_parse_expr(PrattParser *pp, int min_bp);
AstNode **pratt_parse_program(TokenStream *ts, uint32_t *out_count, uint32_t *out_errors);
uint64_t pratt_hash_ast(const AstNode *n);

#endif
