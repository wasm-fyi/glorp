#ifndef SQLI_LEXER_H
#define SQLI_LEXER_H

#include "sqli_tokens.h"

#define SQLI_FLAG_NONE         0u
#define SQLI_FLAG_QUOTE_NONE   (1u << 0)
#define SQLI_FLAG_QUOTE_SINGLE (1u << 1)
#define SQLI_FLAG_QUOTE_DOUBLE (1u << 2)

typedef struct {
    const char *s;
    size_t      slen;
    size_t      pos;
    SqliDialect dialect;
    uint32_t    flags;
    SqliToken   current;
    int         stats_comments;
    int         stats_tokens;
} SqliLexer;

size_t sqli_url_decode(const char *src, size_t len, char *dst, size_t cap);
void sqli_lexer_init(SqliLexer *lx, const char *s, size_t len, SqliDialect dialect, uint32_t flags);
bool sqli_lexer_next(SqliLexer *lx, SqliToken *out);

#endif
