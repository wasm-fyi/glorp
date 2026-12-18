#include "pratt.h"
#include "glorp_shim.h"

typedef AstNode *(*NudFn)(PrattParser *pp, Token tok);
typedef AstNode *(*LedFn)(PrattParser *pp, AstNode *lhs, Token tok);

typedef struct {
    NudFn nud;
    LedFn led;
    int lbp;
    int rbp;
} PrattRule;

static Token peek_tok(PrattParser *pp) {
    return pp->ts->tokens[pp->ts->pos];
}

static Token advance_tok(PrattParser *pp) {
    Token t = pp->ts->tokens[pp->ts->pos];
    if (pp->ts->pos + 1 < pp->ts->count) pp->ts->pos++;
    return t;
}

static int expect_tok(PrattParser *pp, TokenKind k) {
    if (peek_tok(pp).kind == k) {
        advance_tok(pp);
        return 1;
    }
    pp->parse_errors++;
    return 0;
}

static AstNode *alloc_node(PrattParser *pp, AstKind kind) {
    AstNode *n = (AstNode *)glorp_calloc(1, sizeof(AstNode));
    n->kind = kind;
    pp->node_count++;
    return n;
}

/* --- Prefix / Atom (NUD) parselets --- */
static AstNode *nud_int(PrattParser *pp, Token tok) {
    AstNode *n = alloc_node(pp, AST_INT);
    n->val = tok.int_val;
    return n;
}

static AstNode *nud_ident(PrattParser *pp, Token tok) {
    AstNode *n = alloc_node(pp, AST_IDENT);
    n->ident_hash = tok.ident_hash;
    return n;
}

static AstNode *nud_group(PrattParser *pp, Token tok) {
    (void)tok;
    AstNode *e = pratt_parse_expr(pp, 0);
    expect_tok(pp, TOK_RPAREN);
    return e;
}

static AstNode *nud_array(PrattParser *pp, Token tok) {
    (void)tok;
    AstNode *n = alloc_node(pp, AST_ARRAY_LIT);
    size_t cap = 8;
    AstNode **items = (AstNode **)glorp_malloc(cap * sizeof(AstNode *));
    uint16_t cnt = 0;
    while (peek_tok(pp).kind != TOK_RBRACKET && peek_tok(pp).kind != TOK_EOF) {
        if (cnt >= cap) {
            cap *= 2;
            items = (AstNode **)glorp_realloc(items, cap * sizeof(AstNode *));
        }
        items[cnt++] = pratt_parse_expr(pp, 0);
        if (peek_tok(pp).kind == TOK_COMMA) advance_tok(pp);
        else break;
    }
    expect_tok(pp, TOK_RBRACKET);
    n->items = items;
    n->item_count = cnt;
    return n;
}

static AstNode *nud_unary(PrattParser *pp, Token tok) {
    AstNode *n = alloc_node(pp, AST_UNARY);
    n->op = tok.kind;
    /* Prefix binding power 85: weaker than ** (90) and postfix/calls (100), so -2**2 == -(2**2) */
    n->left = pratt_parse_expr(pp, 85);
    return n;
}

/* --- Infix / Postfix (LED) parselets --- */
static const PrattRule *get_rule(TokenKind k);

static AstNode *led_binary(PrattParser *pp, AstNode *lhs, Token tok) {
    const PrattRule *r = get_rule(tok.kind);
    AstNode *n = alloc_node(pp, AST_BINARY);
    n->op = tok.kind;
    n->left = lhs;
    n->right = pratt_parse_expr(pp, r->rbp);
    return n;
}

static AstNode *led_assign(PrattParser *pp, AstNode *lhs, Token tok) {
    (void)tok;
    AstNode *n = alloc_node(pp, AST_ASSIGN);
    n->left = lhs;
    n->right = pratt_parse_expr(pp, 9); /* right-assoc, rbp < lbp(10) */
    return n;
}

static AstNode *led_ternary(PrattParser *pp, AstNode *lhs, Token tok) {
    (void)tok;
    AstNode *n = alloc_node(pp, AST_TERNARY);
    n->left = lhs;
    n->right = pratt_parse_expr(pp, 0);
    expect_tok(pp, TOK_COLON);
    n->extra = pratt_parse_expr(pp, 14); /* right-assoc ternary */
    return n;
}

static AstNode *led_postfix(PrattParser *pp, AstNode *lhs, Token tok) {
    AstNode *n = alloc_node(pp, AST_POSTFIX);
    n->op = tok.kind;
    n->left = lhs;
    return n;
}

static AstNode *led_call(PrattParser *pp, AstNode *lhs, Token tok) {
    (void)tok;
    AstNode *n = alloc_node(pp, AST_CALL);
    n->left = lhs;
    size_t cap = 8;
    AstNode **args = (AstNode **)glorp_malloc(cap * sizeof(AstNode *));
    uint16_t cnt = 0;
    while (peek_tok(pp).kind != TOK_RPAREN && peek_tok(pp).kind != TOK_EOF) {
        if (cnt >= cap) {
            cap *= 2;
            args = (AstNode **)glorp_realloc(args, cap * sizeof(AstNode *));
        }
        args[cnt++] = pratt_parse_expr(pp, 0);
        if (peek_tok(pp).kind == TOK_COMMA) advance_tok(pp);
        else break;
    }
    expect_tok(pp, TOK_RPAREN);
    n->items = args;
    n->item_count = cnt;
    return n;
}

static AstNode *led_index(PrattParser *pp, AstNode *lhs, Token tok) {
    (void)tok;
    AstNode *n = alloc_node(pp, AST_INDEX);
    n->left = lhs;
    n->right = pratt_parse_expr(pp, 0);
    expect_tok(pp, TOK_RBRACKET);
    return n;
}

/* Pratt Binding-Power Table */
static const PrattRule PRATT_TABLE[TOK_COUNT] = {
    [TOK_EOF]        = { NULL,      NULL,        0,   0 },
    [TOK_INT]        = { nud_int,   NULL,        0,   0 },
    [TOK_IDENT]      = { nud_ident, NULL,        0,   0 },
    [TOK_LPAREN]     = { nud_group, led_call,  100,   0 },
    [TOK_RPAREN]     = { NULL,      NULL,        0,   0 },
    [TOK_LBRACKET]   = { nud_array, led_index, 100,   0 },
    [TOK_RBRACKET]   = { NULL,      NULL,        0,   0 },
    [TOK_COMMA]      = { NULL,      NULL,        0,   0 },
    [TOK_SEMI]       = { NULL,      NULL,        0,   0 },
    [TOK_QUESTION]   = { NULL,      led_ternary,15,  14 },
    [TOK_COLON]      = { NULL,      NULL,        0,   0 },
    [TOK_ASSIGN]     = { NULL,      led_assign, 10,   9 },
    [TOK_OROR]       = { NULL,      led_binary, 20,  21 },
    [TOK_ANDAND]     = { NULL,      led_binary, 25,  26 },
    [TOK_PIPE]       = { NULL,      led_binary, 30,  31 },
    [TOK_CARET]      = { NULL,      led_binary, 35,  36 },
    [TOK_AMP]        = { NULL,      led_binary, 40,  41 },
    [TOK_EQEQ]       = { NULL,      led_binary, 45,  46 },
    [TOK_NE]         = { NULL,      led_binary, 45,  46 },
    [TOK_LT]         = { NULL,      led_binary, 50,  51 },
    [TOK_LE]         = { NULL,      led_binary, 50,  51 },
    [TOK_GT]         = { NULL,      led_binary, 50,  51 },
    [TOK_GE]         = { NULL,      led_binary, 50,  51 },
    [TOK_SHL]        = { NULL,      led_binary, 55,  56 },
    [TOK_SHR]        = { NULL,      led_binary, 55,  56 },
    [TOK_PLUS]       = { nud_unary, led_binary, 60,  61 },
    [TOK_MINUS]      = { nud_unary, led_binary, 60,  61 },
    [TOK_STAR]       = { NULL,      led_binary, 70,  71 },
    [TOK_SLASH]      = { NULL,      led_binary, 70,  71 },
    [TOK_PERCENT]    = { NULL,      led_binary, 70,  71 },
    [TOK_POW]        = { NULL,      led_binary, 90,  89 }, /* right-assoc */
    [TOK_BANG]       = { nud_unary, NULL,        0,   0 },
    [TOK_TILDE]      = { nud_unary, NULL,        0,   0 },
    [TOK_PLUSPLUS]   = { nud_unary, led_postfix,95,   0 },
    [TOK_MINUSMINUS] = { nud_unary, led_postfix,95,   0 },
};

static const PrattRule *get_rule(TokenKind k) {
    if (k >= TOK_COUNT) return &PRATT_TABLE[TOK_EOF];
    return &PRATT_TABLE[k];
}

AstNode *pratt_parse_expr(PrattParser *pp, int min_bp) {
    Token tok = advance_tok(pp);
    const PrattRule *r = get_rule(tok.kind);
    if (!r->nud) {
        pp->parse_errors++;
        return alloc_node(pp, AST_INT);
    }
    AstNode *lhs = r->nud(pp, tok);

    while (1) {
        Token next = peek_tok(pp);
        const PrattRule *nr = get_rule(next.kind);
        if (!nr->led || nr->lbp <= min_bp) break;
        advance_tok(pp);
        lhs = nr->led(pp, lhs, next);
    }
    return lhs;
}

AstNode **pratt_parse_program(TokenStream *ts, uint32_t *out_count, uint32_t *out_errors) {
    PrattParser pp = { ts, 0, 0 };
    size_t cap = 32;
    AstNode **stmts = (AstNode **)glorp_malloc(cap * sizeof(AstNode *));
    uint32_t cnt = 0;
    while (peek_tok(&pp).kind != TOK_EOF) {
        while (peek_tok(&pp).kind == TOK_SEMI) advance_tok(&pp);
        if (peek_tok(&pp).kind == TOK_EOF) break;
        if (cnt >= cap) {
            cap *= 2;
            stmts = (AstNode **)glorp_realloc(stmts, cap * sizeof(AstNode *));
        }
        stmts[cnt++] = pratt_parse_expr(&pp, 0);
        if (peek_tok(&pp).kind == TOK_SEMI) advance_tok(&pp);
    }
    *out_count = cnt;
    *out_errors = pp.parse_errors;
    return stmts;
}

uint64_t pratt_hash_ast(const AstNode *n) {
    if (!n) return 0x9e3779b97f4a7c15ULL;
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, ((uint64_t)n->kind << 16) | (uint64_t)n->op);
    h = glorp_fnv1a64_u64(h, (uint64_t)n->val ^ ((uint64_t)n->ident_hash << 32));
    if (n->left) h = glorp_fnv1a64_u64(h, pratt_hash_ast(n->left));
    if (n->right) h = glorp_fnv1a64_u64(h, pratt_hash_ast(n->right));
    if (n->extra) h = glorp_fnv1a64_u64(h, pratt_hash_ast(n->extra));
    for (uint16_t i = 0; i < n->item_count; i++) {
        h = glorp_fnv1a64_u64(h, pratt_hash_ast(n->items[i]));
    }
    return h;
}
