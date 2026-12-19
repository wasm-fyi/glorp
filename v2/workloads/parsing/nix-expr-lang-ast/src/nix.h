#ifndef NIX_H
#define NIX_H

#include "glorp_shim.h"
#include <string.h>
#include <math.h>

#define NIX_MAX_TOKENS  1024
#define NIX_MAX_NODES   1024
#define NIX_MAX_STACK   64

typedef enum {
    NT_EOF = 0,
    NT_ERR,
    NT_ID,
    NT_INT,
    NT_FLOAT,
    NT_STR_BEGIN,     // "
    NT_IND_STR_BEGIN, // ''
    NT_STR_END,       // closing " or ''
    NT_STR_CHUNK,     // literal chunk inside string
    NT_PATH_CHUNK,    // path literal chunk
    NT_PATH_END,
    NT_SEARCH_PATH,   // <nixpkgs>
    NT_URI,
    NT_DOLLAR_BRACE,  // ${
    NT_LBRACE,        // {
    NT_RBRACE,        // }
    NT_LBRACK,        // [
    NT_RBRACK,        // ]
    NT_LPAREN,        // (
    NT_RPAREN,        // )
    NT_SEMI,          // ;
    NT_COLON,         // :
    NT_COMMA,         // ,
    NT_DOT,           // .
    NT_AT,            // @
    NT_QMARK,         // ?
    NT_ASSIGN,        // =
    NT_ELLIPSIS,      // ...
    NT_IMPL,          // ->
    NT_OR_OP,         // ||
    NT_AND_OP,        // &&
    NT_EQ,            // ==
    NT_NEQ,           // !=
    NT_LT,            // <
    NT_LE,            // <=
    NT_GT,            // >
    NT_GE,            // >=
    NT_UPDATE,        // //
    NT_CONCAT,        // ++
    NT_PLUS,          // +
    NT_MINUS,         // -
    NT_MUL,           // *
    NT_DIV,           // /
    NT_NOT,           // !
    // Keywords
    NT_KW_LET,
    NT_KW_IN,
    NT_KW_REC,
    NT_KW_WITH,
    NT_KW_INHERIT,
    NT_KW_ASSERT,
    NT_KW_IF,
    NT_KW_THEN,
    NT_KW_ELSE,
    NT_KW_OR,
} NixTokKind;

typedef struct {
    NixTokKind kind;
    const char *str;
    uint32_t len;
    int64_t i64_val;
    double f64_val;
    uint32_t line;
} NixTok;

typedef enum {
    NA_INVALID = 0,
    NA_INT,
    NA_FLOAT,
    NA_BOOL,
    NA_NULL,
    NA_STR,
    NA_PATH,
    NA_SEARCH_PATH,
    NA_VAR,
    NA_LIST,
    NA_ATTRSET,
    NA_LAMBDA,
    NA_LET,
    NA_WITH,
    NA_ASSERT,
    NA_IF,
    NA_SELECT,
    NA_HAS_ATTR,
    NA_APP,
    NA_BINOP,
    NA_UNOP,
} NixAstKind;

typedef struct {
    const char *name; // NULL if dynamic expr
    uint32_t len;
    int32_t dyn_expr; // -1 if static name
} NixAttrSeg;

typedef struct {
    NixAttrSeg *segs;
    uint32_t seg_cnt;
    int32_t val_expr;
    bool is_inherit;
    int32_t inherit_from; // -1 if bare inherit
} NixBinding;

typedef struct {
    const char *name;
    uint32_t len;
    int32_t def_expr; // -1 if required
} NixFormal;

typedef struct {
    int32_t *items;
    uint32_t count;
} NixNodeList;

typedef struct {
    bool is_string;
    const char *lit;
    uint32_t len;
    int32_t expr; // -1 for lit, >= 0 for antiquote ${expr}
} NixInterpPart;

typedef struct {
    NixAstKind kind;
    union {
        int64_t ival;
        double fval;
        bool bval;
        struct {
            const char *name;
            uint32_t len;
        } var;
        struct {
            NixInterpPart *parts;
            uint32_t count;
            bool is_indented;
        } interp;
        struct {
            int32_t *elems;
            uint32_t count;
        } list;
        struct {
            NixBinding *binds;
            uint32_t count;
            bool is_rec;
        } attrs;
        struct {
            const char *arg_name;
            uint32_t arg_len;
            NixFormal *formals;
            uint32_t formal_cnt;
            bool has_formals;
            bool ellipsis;
            int32_t body;
        } lambda;
        struct {
            NixBinding *binds;
            uint32_t count;
            int32_t body;
        } let_expr;
        struct {
            int32_t left;
            int32_t right;
        } pair;
        struct {
            int32_t cond;
            int32_t then_e;
            int32_t else_e;
        } cond;
        struct {
            int32_t base;
            NixAttrSeg *path;
            uint32_t path_cnt;
            int32_t def_expr; // -1 if none
        } select;
        struct {
            NixTokKind op;
            int32_t left;
            int32_t right;
        } op;
    } u;
} NixNode;

typedef struct {
    const char *src;
    uint32_t src_len;
    NixTok *tokens;
    uint32_t tok_cnt;
    uint32_t pos;
    NixNode *nodes;
    uint32_t node_cnt;
    uint32_t antiquote_depth_max;
    uint32_t errors;
} NixParser;

void nix_lex(NixParser *p, const char *src, uint32_t len);
int32_t nix_parse(NixParser *p);
uint64_t nix_hash_ast(const NixParser *p, int32_t root, uint64_t seed);
uint64_t nix_eval_program(const NixParser *p, int32_t root, uint64_t seed);

const char *nix_get_corpus(uint32_t idx, uint32_t *out_len);
uint32_t nix_corpus_count(void);
const char *nix_build_procedural(uint32_t seed, uint32_t *out_len);

#endif
