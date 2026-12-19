#ifndef SQLI_TOKENS_H
#define SQLI_TOKENS_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* Libinjection-compatible single-byte token type codes */
typedef enum {
    TOK_NONE           = 0,
    TOK_KEYWORD        = 'k',
    TOK_UNION          = 'U',
    TOK_GROUP          = 'B',
    TOK_EXPRESSION     = 'E',
    TOK_SQLTYPE        = 't',
    TOK_FUNCTION       = 'f',
    TOK_BAREWORD       = 'n',
    TOK_NUMBER         = '1',
    TOK_VARIABLE       = 'v',
    TOK_STRING         = 's',
    TOK_OPERATOR       = 'o',
    TOK_LOGIC_OP       = '&',
    TOK_COMMENT        = 'c',
    TOK_COLLATE        = 'A',
    TOK_LEFTPARENS     = '(',
    TOK_RIGHTPARENS    = ')',
    TOK_LEFTBRACE      = '{',
    TOK_RIGHTBRACE     = '}',
    TOK_DOT            = '.',
    TOK_COMMA          = ',',
    TOK_COLON          = ':',
    TOK_SEMICOLON      = ';',
    TOK_TSQL           = 'T',
    TOK_UNKNOWN        = '?',
    TOK_EVIL           = 'X',
    TOK_BACKSLASH      = '\\'
} SqliTokType;

typedef enum {
    DIALECT_ANSI   = 0,
    DIALECT_MYSQL  = 1,
    DIALECT_PGSQL  = 2,
    DIALECT_MSSQL  = 3
} SqliDialect;

#define SQLI_MAX_TOK_LEN 32
#define SQLI_RING_CAP    8  /* power-of-two ring buffer holding folding window + 5-gram */

typedef struct {
    char     type;
    char     str_open;
    char     str_close;
    uint8_t  len;
    uint16_t pos;
    uint16_t count;
    char     val[SQLI_MAX_TOK_LEN];
} SqliToken;

typedef struct {
    SqliToken slots[SQLI_RING_CAP];
    uint32_t  head;
    uint32_t  count;
} TokenRing;

static inline void token_ring_init(TokenRing *r) {
    r->head = 0;
    r->count = 0;
}

static inline void token_ring_push(TokenRing *r, const SqliToken *t) {
    uint32_t idx = (r->head + r->count) & (SQLI_RING_CAP - 1u);
    if (r->count == SQLI_RING_CAP) {
        r->head = (r->head + 1u) & (SQLI_RING_CAP - 1u);
        idx = (r->head + r->count - 1u) & (SQLI_RING_CAP - 1u);
    } else {
        r->count++;
    }
    r->slots[idx] = *t;
}

static inline SqliToken *token_ring_at(TokenRing *r, uint32_t i) {
    return &r->slots[(r->head + i) & (SQLI_RING_CAP - 1u)];
}

#endif
