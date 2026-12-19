#ifndef SQLI_FOLD_H
#define SQLI_FOLD_H

#include "sqli_tokens.h"
#include "sqli_lexer.h"

typedef struct {
    TokenRing ring;
    char      fingerprint[8]; /* 5-gram fingerprint + NUL */
    uint8_t   fp_len;
    int       folded_events;
    int       total_tokens;
} SqliFolder;

void sqli_fold_stream(const char *input, size_t len, SqliDialect dialect, uint32_t flags, SqliFolder *out);

#endif
