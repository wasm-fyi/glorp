#ifndef GLORP_DEFLATE_CORPUS_H
#define GLORP_DEFLATE_CORPUS_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    const char *name;
    uint8_t *data;
    size_t size;
    int level;
    int strategy;
} DeflateCorpusSlice;

typedef struct {
    DeflateCorpusSlice slices[4];
    size_t count;
    uint8_t *preset_dict;
    size_t preset_dict_size;
} DeflateCorpusSet;

DeflateCorpusSet deflate_build_corpora(void);

#endif /* GLORP_DEFLATE_CORPUS_H */
