#ifndef MINIC_COMPILER_H
#define MINIC_COMPILER_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"

/* ---------------- Dynamic Byte Buffer ---------------- */
typedef struct {
    uint8_t *data;
    size_t len;
    size_t cap;
} ByteBuf;

static inline void bb_init(ByteBuf *b, size_t cap) {
    b->cap = cap ? cap : 256;
    b->data = (uint8_t *)glorp_malloc(b->cap);
    b->len = 0;
}

static inline void bb_reserve(ByteBuf *b, size_t extra) {
    if (b->len + extra <= b->cap) return;
    size_t ncap = b->cap * 2;
    while (ncap < b->len + extra) ncap *= 2;
    b->data = (uint8_t *)glorp_realloc(b->data, ncap);
    b->cap = ncap;
}

static inline void bb_push(ByteBuf *b, uint8_t v) {
    bb_reserve(b, 1);
    b->data[b->len++] = v;
}

static inline void bb_append(ByteBuf *b, const void *src, size_t n) {
    if (!n) return;
    bb_reserve(b, n);
    memcpy(b->data + b->len, src, n);
    b->len += n;
}

static inline void bb_uleb(ByteBuf *b, uint32_t v) {
    do {
        uint8_t byte = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v) byte |= 0x80u;
        bb_push(b, byte);
    } while (v);
}

static inline void bb_sleb(ByteBuf *b, int32_t v) {
    for (;;) {
        uint8_t byte = (uint8_t)(v & 0x7f);
        v >>= 7;
        bool done = (v == 0 && (byte & 0x40) == 0) || (v == -1 && (byte & 0x40) != 0);
        if (!done) byte |= 0x80u;
        bb_push(b, byte);
        if (done) break;
    }
}

/* ---------------- Tokens ---------------- */
typedef enum {
    TOK_EOF = 0,
    TOK_IDENT,
    TOK_NUM,
    TOK_INT,
    TOK_CHAR,
    TOK_VOID,
    TOK_IF,
    TOK_ELSE,
    TOK_WHILE,
    TOK_FOR,
    TOK_DO,
    TOK_BREAK,
    TOK_CONTINUE,
    TOK_RETURN,
    TOK_SIZEOF,
    /* Punctuators & Operators */
    TOK_LPAREN, TOK_RPAREN,
    TOK_LBRACE, TOK_RBRACE,
    TOK_LBRACK, TOK_RBRACK,
    TOK_SEMI, TOK_COMMA, TOK_QMARK, TOK_COLON,
    TOK_PLUS, TOK_MINUS, TOK_STAR, TOK_SLASH, TOK_PERCENT,
    TOK_AMP, TOK_PIPE, TOK_CARET, TOK_TILDE, TOK_BANG,
    TOK_SHL, TOK_SHR,
    TOK_ANDAND, TOK_OROR,
    TOK_EQ, TOK_NE, TOK_LT, TOK_LE, TOK_GT, TOK_GE,
    TOK_ASSIGN,
    TOK_PLUS_EQ, TOK_MINUS_EQ, TOK_STAR_EQ, TOK_SLASH_EQ, TOK_PERCENT_EQ,
    TOK_AMP_EQ, TOK_PIPE_EQ, TOK_CARET_EQ, TOK_SHL_EQ, TOK_SHR_EQ,
    TOK_INC, TOK_DEC
} TokenKind;

typedef struct {
    TokenKind kind;
    const char *start;
    uint32_t len;
    int32_t num;
    uint32_t line;
} Token;

typedef struct {
    Token *tokens;
    uint32_t count;
    uint32_t cap;
} TokenList;

/* ---------------- Types ---------------- */
typedef enum {
    TY_VOID = 0,
    TY_CHAR,
    TY_INT,
    TY_PTR,
    TY_ARRAY
} TypeKind;

typedef struct Type Type;
struct Type {
    TypeKind kind;
    Type *base;       /* for TY_PTR / TY_ARRAY */
    uint32_t arr_len; /* for TY_ARRAY */
    uint32_t size;    /* size in bytes */
    uint32_t align;   /* alignment in bytes */
};

static inline Type *ty_new(TypeKind k, Type *base, uint32_t arr_len) {
    Type *t = (Type *)glorp_calloc(1, sizeof(Type));
    t->kind = k;
    t->base = base;
    t->arr_len = arr_len;
    if (k == TY_VOID) { t->size = 0; t->align = 1; }
    else if (k == TY_CHAR) { t->size = 1; t->align = 1; }
    else if (k == TY_INT || k == TY_PTR) { t->size = 4; t->align = 4; }
    else if (k == TY_ARRAY) {
        t->size = base->size * arr_len;
        t->align = base->align;
    }
    return t;
}

static inline bool ty_is_ptr_like(const Type *t) {
    return t && (t->kind == TY_PTR || t->kind == TY_ARRAY);
}

static inline uint32_t ty_elem_size(const Type *t) {
    if (!t || !t->base) return 1;
    return t->base->size ? t->base->size : 1;
}

/* ---------------- Symbols ---------------- */
typedef enum {
    SYM_GLOBAL = 0,
    SYM_LOCAL,
    SYM_PARAM,
    SYM_FUNC
} SymKind;

typedef struct Symbol {
    const char *name;
    uint32_t name_len;
    SymKind kind;
    Type *type;
    bool addr_taken;    /* if true (or array), lives on shadow stack */
    bool is_defined;    /* for functions */
    uint32_t local_idx; /* Wasm local index if scalar non-escaping */
    uint32_t mem_off;   /* global linear memory addr OR shadow-stack offset */
    uint32_t func_idx;  /* Wasm function index */
    int32_t init_val;   /* scalar global initializer */
    bool has_init;
    struct Symbol *next_in_scope;
} Symbol;

/* ---------------- AST ---------------- */
typedef enum {
    EXPR_NUM = 0,
    EXPR_VAR,
    EXPR_UNARY,
    EXPR_POSTFIX,
    EXPR_BINARY,
    EXPR_ASSIGN,
    EXPR_TERNARY,
    EXPR_CALL,
    EXPR_INDEX,
    EXPR_DEREF,
    EXPR_ADDR,
    EXPR_SIZEOF
} ExprKind;

typedef struct Expr Expr;
struct Expr {
    ExprKind kind;
    TokenKind op;
    Type *type;
    int32_t num;
    const char *name;
    uint32_t name_len;
    Symbol *sym;
    Expr *lhs;
    Expr *rhs;
    Expr *third;
    Expr **args;
    uint32_t nargs;
    Type *sizeof_ty;
};

typedef enum {
    STMT_BLOCK = 0,
    STMT_VARDECL,
    STMT_EXPR,
    STMT_IF,
    STMT_WHILE,
    STMT_FOR,
    STMT_DOWHILE,
    STMT_BREAK,
    STMT_CONTINUE,
    STMT_RETURN,
    STMT_EMPTY
} StmtKind;

typedef struct Stmt Stmt;
struct Stmt {
    StmtKind kind;
    /* Block */
    Stmt **stmts;
    uint32_t nstmts;
    /* VarDecl */
    const char *var_name;
    uint32_t var_name_len;
    Type *var_type;
    Expr *var_init;
    Symbol *var_sym;
    /* Control flow / Expr */
    Expr *cond;
    Expr *expr;
    Stmt *init_stmt;
    Expr *init_expr;
    Expr *step_expr;
    Stmt *then_br;
    Stmt *else_br;
    Stmt *body;
};

typedef struct {
    const char *name;
    uint32_t name_len;
    Type *type;
    Symbol *sym;
} ParamDecl;

typedef struct {
    const char *name;
    uint32_t name_len;
    Type *ret_type;
    ParamDecl *params;
    uint32_t nparams;
    Stmt *body; /* NULL if forward prototype */
    Symbol *sym;
    uint32_t num_wasm_locals; /* excluding params */
    uint32_t fp_local;        /* Wasm local index for shadow frame pointer */
    uint32_t ret_tmp_local;   /* Wasm local index for return value temp */
    uint32_t scratch_local;   /* Wasm local index for lvalue/inc-dec scratch */
    uint32_t frame_size;      /* aligned shadow-stack frame size in bytes */
} FuncDecl;

typedef struct {
    const char *name;
    uint32_t name_len;
    Type *type;
    bool has_init;
    int32_t init_val;
    int32_t *arr_init;
    uint32_t arr_init_len;
    Symbol *sym;
} GlobalDecl;

typedef struct {
    GlobalDecl *globals;
    uint32_t nglobals;
    FuncDecl *funcs;
    uint32_t nfuncs;
    uint32_t data_base;
    uint32_t data_size;
    uint8_t *data_init;
} Program;

/* ---------------- Pipeline Entry Points ---------------- */
bool mc_lex(const char *src, TokenList *out);
Program *mc_parse(const TokenList *tl);
bool mc_sema(Program *prog);
bool mc_codegen_wasm(const Program *prog, ByteBuf *out_wasm);
bool mc_wasm_verify_and_run(const uint8_t *wasm, size_t len, const char *entry_name,
                            const int32_t *args, uint32_t nargs, int32_t *out_ret,
                            uint32_t *out_steps);

typedef struct {
    const char *name;
    const char *source;
    int32_t args[4];
    uint32_t nargs;
    int32_t expected_ret;
} MiniCProgram;

uint32_t mc_get_programs(const MiniCProgram **out_list);

#endif /* MINIC_COMPILER_H */
