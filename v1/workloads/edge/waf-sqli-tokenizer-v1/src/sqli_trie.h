#ifndef SQLI_TRIE_H
#define SQLI_TRIE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define SQLI_TRIE_MAX_NODES 512

typedef struct {
    uint16_t first_child;
    uint16_t next_sibling;
    char     ch;
    uint8_t  is_terminal;
    uint16_t rule_id;
} SqliTrieNode;

typedef struct {
    SqliTrieNode nodes[SQLI_TRIE_MAX_NODES];
    uint16_t     node_count;
    uint16_t     pattern_count;
} SqliTrie;

void sqli_trie_init(SqliTrie *trie);
uint16_t sqli_trie_match(const SqliTrie *trie, const char *fp, size_t len);

#endif
