#ifndef JQ_H
#define JQ_H

#include "glorp_shim.h"
#include "yyjson.h"

#define JQ_MAX_TOKENS 1024
#define JQ_MAX_NODES  1024
#define JQ_MAX_ENTRIES 512
#define JQ_MAX_ARGS   256
#define JQ_MAX_RESULTS 128

typedef enum {
    JT_EOF = 0,
    JT_ERR,
    JT_DOT,       // .
    JT_DOTDOT,    // ..
    JT_PIPE,      // |
    JT_COMMA,     // ,
    JT_COLON,     // :
    JT_SEMI,      // ;
    JT_QMARK,     // ?
    JT_ALT,       // //
    JT_LPAREN,    // (
    JT_RPAREN,    // )
    JT_LBRACK,    // [
    JT_RBRACK,    // ]
    JT_LBRACE,    // {
    JT_RBRACE,    // }
    JT_PLUS,      // +
    JT_MINUS,     // -
    JT_STAR,      // *
    JT_SLASH,     // /
    JT_PCT,       // %
    JT_EQ,        // ==
    JT_NE,        // !=
    JT_LT,        // <
    JT_LE,        // <=
    JT_GT,        // >
    JT_GE,        // >=
    JT_IDENT,
    JT_VAR,       // $name
    JT_STR,
    JT_NUM,
    JT_KW_TRUE,
    JT_KW_FALSE,
    JT_KW_NULL,
    JT_KW_AND,
    JT_KW_OR,
    JT_KW_NOT,
    JT_KW_IF,
    JT_KW_THEN,
    JT_KW_ELIF,
    JT_KW_ELSE,
    JT_KW_END,
    JT_KW_TRY,
    JT_KW_CATCH,
    JT_KW_AS,
} JqTokKind;

typedef struct {
    JqTokKind kind;
    uint32_t off;
    uint32_t len;
    double num_val;
} JqTok;

typedef enum {
    JN_INVALID = 0,
    JN_IDENTITY,    // .
    JN_RECURSE,     // ..
    JN_FIELD,       // .foo or expr.foo
    JN_ITER,        // .[] or expr[]
    JN_INDEX,       // .[idx] or expr[idx]
    JN_SLICE,       // .[a:b]
    JN_OPT,         // expr?
    JN_PIPE,        // a | b
    JN_COMMA,       // a , b
    JN_AS,          // expr as $var | body
    JN_VAR,         // $var
    JN_LITERAL,     // null / bool / num / str
    JN_ARRAY,       // [ elem_expr ]
    JN_OBJECT,      // { k: v, ... }
    JN_TRY,         // try body catch handler
    JN_IF,          // if cond then t else f end
    JN_BINOP,       // + - * / % == != < <= > >= and or //
    JN_UNOP,        // - not
    JN_CALL,        // select(e), map(e), has(e), keys, length, type, empty, ...
} JqNodeKind;

typedef struct {
    int32_t key_node;   // -1 if static key string; >= 0 if dynamic key expr
    uint32_t key_off;
    uint32_t key_len;
    int32_t val_node;   // -1 for shorthand { foo } -> .foo
    uint8_t is_shorthand;
} JqObjEntry;

typedef enum {
    JLIT_NULL = 0,
    JLIT_BOOL,
    JLIT_NUM,
    JLIT_STR,
} JqLitKind;

typedef struct {
    JqNodeKind kind;
    int32_t left;
    int32_t right;
    int32_t third;
    JqTokKind op;
    JqLitKind lit_kind;
    double num_val;
    uint32_t str_off;
    uint32_t str_len;
    uint32_t entry_off;
    uint32_t entry_cnt;
} JqNode;

typedef struct {
    const char *src;
    uint32_t src_len;
    JqTok tokens[JQ_MAX_TOKENS];
    uint32_t tok_cnt;
    uint32_t pos;
    JqNode nodes[JQ_MAX_NODES];
    uint32_t node_cnt;
    JqObjEntry entries[JQ_MAX_ENTRIES];
    uint32_t entry_cnt;
    char *str_pool;
    uint32_t str_len;
    uint32_t str_cap;
    uint32_t simd_chunks;
    uint32_t errors;
} JqParser;

typedef enum {
    JV_NULL = 0,
    JV_BOOL,
    JV_NUM,
    JV_STR,
    JV_ARR,
    JV_OBJ,
} JqValKind;

typedef struct JqVal {
    JqValKind kind;
    union {
        bool b;
        double num;
        struct {
            const char *ptr;
            uint32_t len;
        } str;
        struct {
            struct JqVal *items;
            uint32_t count;
        } arr;
        struct {
            const char **keys;
            uint32_t *klens;
            struct JqVal *vals;
            uint32_t count;
        } obj;
    } u;
} JqVal;

typedef struct {
    JqVal items[JQ_MAX_RESULTS];
    uint32_t count;
} JqValList;

void jq_parser_init(JqParser *p, const char *src, uint32_t len);
int32_t jq_parse(JqParser *p);

JqVal jq_val_from_yyjson(yyjson_val *v);
uint64_t jq_eval_and_hash(const JqParser *p, int32_t root_node, JqVal input, uint64_t seed);

#endif
