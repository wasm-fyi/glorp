#ifndef CTC_H
#define CTC_H

#include "glorp_shim.h"
#include <stdint.h>

#define CTC_VOCAB 32
#define CTC_BLANK 0
#define CTC_NEG_INF (-1.0e30f)

typedef struct {
    int32_t parent;
    uint8_t ch;
    int32_t len;
    uint64_t hash;
} TrieNode;

typedef struct {
    TrieNode *nodes;
    int32_t count;
    int32_t cap;
    int32_t *ht_slots;   // open-addressed (parent, ch) -> node_idx
    int32_t ht_mask;
} PrefixTrie;

typedef struct {
    int32_t node_idx;
    float p_blank;
    float p_non_blank;
    float p_total;
    float lm_score;
    float combined;
} BeamHyp;

typedef struct {
    int32_t *node_to_pos; // or open-addressed hash table for active frame merge
    int32_t *keys;
    int32_t *vals;
    int32_t mask;
    BeamHyp *hyps;
    int32_t count;
    int32_t cap;
    uint32_t merges;
} HypArena;

typedef struct {
    float lm_bigram[CTC_VOCAB][CTC_VOCAB];
} CharLm;

typedef struct {
    int32_t T;
    float *logits;     // [T * CTC_VOCAB]
    float *log_probs;  // [T * CTC_VOCAB]
} AcousticSeq;

typedef struct {
    char text[256];
    int32_t len;
    float beam_acoustic_score;
    float beam_total_score;
    float greedy_score;
    uint32_t merges;
    int32_t trie_nodes;
    uint64_t prefix_hash;
} CtcDecodeResult;

/* acoustic_sim.c */
char ctc_id_to_char(uint8_t id);
uint8_t ctc_char_to_id(char c);
void ctc_init_lm(CharLm *lm);
AcousticSeq *ctc_synthesize_utterance(const char *target_text, uint64_t seed);

/* trie.c */
PrefixTrie *trie_create(int32_t cap);
int32_t trie_get_or_insert(PrefixTrie *t, int32_t parent, uint8_t ch);
void trie_extract_text(const PrefixTrie *t, int32_t node_idx, char *out, int32_t *out_len);

HypArena *hyp_arena_create(int32_t cap);
void hyp_arena_reset(HypArena *a);
void hyp_arena_add(HypArena *a, int32_t node_idx, float add_pb, float add_pnb, float lm_score, float lm_weight);

/* beam_search.c */
float log_sum_exp(float a, float b);
void compute_frame_log_softmax(AcousticSeq *seq);
float ctc_greedy_score(const AcousticSeq *seq);
CtcDecodeResult ctc_prefix_beam_search(
    const AcousticSeq *seq,
    const CharLm *lm,
    int32_t beam_width,
    int32_t top_k,
    float lm_weight
);

#endif
