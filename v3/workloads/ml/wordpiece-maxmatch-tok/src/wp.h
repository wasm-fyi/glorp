#ifndef WP_H
#define WP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define WP_PAD_ID   0u
#define WP_UNK_ID   1u
#define WP_CLS_ID   2u
#define WP_SEP_ID   3u
#define WP_MASK_ID  4u

#define WP_HASH_CAP 2048u
#define WP_MAX_VOCAB 1024u
#define WP_MAX_TOKEN_LEN 32u
#define WP_MAX_INPUT_CHARS_PER_WORD 100u

typedef struct {
    uint64_t hash;
    uint32_t token_id;
    uint16_t offset;
    uint8_t len;
    uint8_t occupied;
} WpSlot;

typedef struct {
    WpSlot slots[WP_HASH_CAP];
    const char *tokens[WP_MAX_VOCAB];
    uint8_t token_lens[WP_MAX_VOCAB];
    char arena[16384];
    uint32_t arena_used;
    uint32_t vocab_size;
} WpVocab;

void wp_vocab_init(WpVocab *v);
int32_t wp_vocab_lookup(const WpVocab *v, const char *s, size_t len, bool is_cont);
const char *wp_vocab_token(const WpVocab *v, uint32_t id, uint8_t *out_len);

size_t wp_normalize_text_simd(const char *src, size_t len, char *dst, size_t cap);
size_t wp_tokenize_sequence(
    const WpVocab *v,
    const char *norm_text,
    size_t norm_len,
    uint32_t *out_ids,
    size_t max_ids
);
int32_t wp_pool_embedding_dot(const uint32_t *ids, size_t count);

#endif
