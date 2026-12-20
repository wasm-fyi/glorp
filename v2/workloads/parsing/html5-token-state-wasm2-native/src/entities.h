#ifndef HTML5_ENTITIES_H
#define HTML5_ENTITIES_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    const char *name; /* without leading '&', may include trailing ';' */
    uint32_t cp1;
    uint32_t cp2;
} HtmlEntityDef;

typedef struct {
    int32_t child_head;
    int32_t sibling_next;
    int32_t entity_idx; /* -1 if non-terminal */
    uint8_t ch;
} EntityTrieNode;

typedef struct {
    EntityTrieNode *nodes;
    size_t count;
    size_t cap;
} EntityTrie;

void html5_entity_trie_init(EntityTrie *trie);

/* Returns longest matching entity index (-1 if none), and sets *matched_len. */
int32_t html5_entity_trie_match(const EntityTrie *trie, const char *input, size_t len, size_t *matched_len);
const HtmlEntityDef *html5_entity_get(int32_t idx);

/* WHATWG numeric character reference replacement (Windows-1252 C1 + invalid codepoints). */
uint32_t html5_numeric_charref_fixup(uint32_t cp, bool *had_error);

/* Encode a Unicode codepoint as UTF-8 into out[0..3]; returns byte length (1..4). */
size_t html5_encode_utf8(uint32_t cp, char *out);

#endif
