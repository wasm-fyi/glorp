#ifndef INVERTED_INDEX_VB_H
#define INVERTED_INDEX_VB_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define NUM_DOCS 1024
#define VOCAB_SIZE 256
#define DICT_CAP 512
#define MAX_QUERY_TERMS 8
#define TOP_K 10

typedef struct {
    uint32_t hash;
    uint16_t term_len;
    uint8_t occupied;
    char term[20];
    uint32_t df;
    uint32_t blob_off;
    uint32_t blob_len;
    double idf;
    double upper_bound;
} TermEntry;

typedef struct {
    TermEntry dict[DICT_CAP];
    uint16_t doc_len[NUM_DOCS];
    double avg_dl;
    uint8_t *blob_arena;
    uint32_t blob_used;
    uint32_t blob_cap;
    uint32_t term_count;
} InvertedIndex;

typedef struct {
    const uint8_t *ptr;
    const uint8_t *end;
    uint32_t cur_doc;
    uint32_t cur_tf;
    double idf;
    double upper_bound;
    bool exhausted;
} PostingCursor;

typedef struct {
    uint32_t doc_id;
    double score;
} ScoredDoc;

typedef struct {
    uint32_t count;
    uint32_t docs_scored;
    uint32_t cursor_advances;
    ScoredDoc results[TOP_K];
} QueryResult;

/* vbyte.c */
uint32_t vbyte_encode_u32(uint8_t *dst, uint32_t val);
uint32_t vbyte_decode_u32(const uint8_t **ptr);
void cursor_init(PostingCursor *c, const InvertedIndex *idx, const TermEntry *te);
bool cursor_next(PostingCursor *c);
bool cursor_advance_to(PostingCursor *c, uint32_t target_doc);

/* index.c */
const char *vocab_word(uint32_t id);
void build_inverted_index(InvertedIndex *idx);
const TermEntry *lookup_term(const InvertedIndex *idx, const char *term, size_t len);
double bm25_tf_score(double idf, uint32_t tf, uint32_t doc_len, double avg_dl);

/* wand.c */
QueryResult query_wand(const InvertedIndex *idx, const TermEntry *const *terms, uint32_t n_terms);
QueryResult query_daat(const InvertedIndex *idx, const TermEntry *const *terms, uint32_t n_terms);

#endif
