#ifndef SQLI_KEYWORDS_H
#define SQLI_KEYWORDS_H

#include "sqli_tokens.h"

char sqli_lookup_keyword(const char *word, size_t len, SqliDialect dialect);

#endif
