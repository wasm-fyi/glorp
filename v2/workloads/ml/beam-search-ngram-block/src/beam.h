#ifndef GLORP_BEAM_H
#define GLORP_BEAM_H

#include <stdint.h>
#include <stddef.h>

#define VOCAB_SIZE      512u
#define BOS_TOKEN       1u
#define EOS_TOKEN       2u
#define MAX_STEPS       48u
#define MAX_BEAM        8u
#define MAX_TRIE_NODES  1024u
#define MAX_COMPLETED   32u

typedef struct {
    int32_t parent;
    uint16_t token;
    uint16_t depth;
    float raw_logprob;
    float wu_score;
} TrieNode;

typedef struct {
    uint16_t tokens[MAX_STEPS + 2];
    uint16_t length;
    float raw_logprob;
    float wu_score;
    uint8_t finished;
} Hypothesis;

typedef struct {
    uint32_t beam_width;
    uint32_t max_steps;
    uint32_t ngram_block_size;
    float wu_alpha;
    uint64_t seed;
} BeamConfig;

typedef struct {
    TrieNode *nodes;
    uint32_t num_nodes;
    int32_t active_nodes[MAX_BEAM];
    uint32_t num_active;
    Hypothesis completed[MAX_COMPLETED];
    uint32_t num_completed;
    float *logits_buf;
    float *logprobs_buf;
    float *vocab_proj;
} BeamWorkspace;

BeamWorkspace *beam_ws_create(uint64_t seed);
float wu_length_penalty(uint32_t length, float alpha);
uint32_t beam_search_decode(
    BeamWorkspace *ws,
    const BeamConfig *cfg,
    Hypothesis *out_hyps,
    uint32_t max_out
);
int check_no_repeat_ngrams(const uint16_t *tokens, uint32_t length, uint32_t n);

#endif
