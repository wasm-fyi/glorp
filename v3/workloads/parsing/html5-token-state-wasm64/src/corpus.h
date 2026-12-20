#ifndef HTML5_CORPUS_H
#define HTML5_CORPUS_H

#include <stddef.h>

size_t html5_corpus_count(void);
const char *html5_corpus_doc(size_t idx, size_t *out_len);

/* Synthesizes a large deterministic HTML5 document (~16 KB) into a heap buffer. */
char *html5_synth_large_doc(size_t *out_len);

#endif
