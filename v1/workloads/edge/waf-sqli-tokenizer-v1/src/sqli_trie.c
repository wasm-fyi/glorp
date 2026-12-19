#include "sqli_trie.h"
#include "string.h"

/* Representative 5-gram libinjection SQLi structural fingerprints */
static const char *const SQLI_FINGERPRINTS[] = {
    "1&1",   "1&s",   "1&v",   "1&n",   "1&f(",  "1&1c",  "1&sc",  "1&vc",
    "s&1",   "s&s",   "s&v",   "s&n",   "s&f(",  "s&1c",  "s&sc",  "s&vc",
    "n&1",   "n&s",   "n&v",   "n&n",   "1&k",   "s&k",
    "1)&1",  "1)&s",  "1)&v",  "s)&1",  "s)&s",  "s)&v",
    "1))&1", "s))&1", "1)o1",  "s)o1",
    "1UE",   "sUE",   "nUE",   "1)UE",  "s)UE",  "1Uk",   "sUk",
    "1;E",   "s;E",   "n;E",   "1);E",  "s);E",  "1;T",   "s;T",   "1);T",  "s);T",
    "1;Ef(", "s;Ef(", "1;Ek",  "s;Ek",
    "1o1",   "1os",   "so1",   "sos",   "1ov",   "sov",
    "1of(",  "sof(",  "1&f(1", "s&f(1", "1&f(s", "s&f(s",
    "1c",    "sc",    "1)c",   "s)c",
    "1&UE",  "s&UE",  "1k1",   "sk1",   "1ks",   "sks",
    "1oE",   "soE",   "1(1)",  "1,(1)", "s,(1)",
    "1;f(",  "s;f(",  "1);f(", "s);f(",
    "1B1",   "sB1",   "1Bn",   "sBn",   "1)B1",  "s)B1",
    "1&1;E", "s&1;E", "1&1UE", "s&1UE",
    "E1",    "Ek",    "Ef(",   "T",     "UE",    "UEk",
    "1,1",   "s,1",   "1)o(1", "s)o(1",
    "1&(1)", "s&(1)", "1&1&1", "s&1&1", "1&s&1", "s&s&1",
    "1&1B1", "s&1B1", "1k(1)", "sk(1)", "1ok1",  "sok1",
    "1T",    "sT",    "1)T",   "s)T"
};

static void trie_insert(SqliTrie *trie, const char *pat, uint16_t rule_id) {
    uint16_t cur = 0;
    for (size_t i = 0; pat[i]; i++) {
        char c = pat[i];
        uint16_t child = trie->nodes[cur].first_child;
        uint16_t found = 0;
        while (child != 0) {
            if (trie->nodes[child].ch == c) {
                found = child;
                break;
            }
            child = trie->nodes[child].next_sibling;
        }
        if (found == 0) {
            if (trie->node_count >= SQLI_TRIE_MAX_NODES) return;
            uint16_t nid = trie->node_count++;
            memset(&trie->nodes[nid], 0, sizeof(SqliTrieNode));
            trie->nodes[nid].ch = c;
            trie->nodes[nid].next_sibling = trie->nodes[cur].first_child;
            trie->nodes[cur].first_child = nid;
            found = nid;
        }
        cur = found;
    }
    trie->nodes[cur].is_terminal = 1;
    trie->nodes[cur].rule_id = rule_id;
    trie->pattern_count++;
}

void sqli_trie_init(SqliTrie *trie) {
    memset(trie, 0, sizeof(*trie));
    trie->node_count = 1; /* node 0 = root */
    size_t n = sizeof(SQLI_FINGERPRINTS) / sizeof(SQLI_FINGERPRINTS[0]);
    for (size_t i = 0; i < n; i++) {
        trie_insert(trie, SQLI_FINGERPRINTS[i], (uint16_t)(i + 1u));
    }
}

uint16_t sqli_trie_match(const SqliTrie *trie, const char *fp, size_t len) {
    if (len == 0) return 0;
    uint16_t cur = 0;
    uint16_t best_rule = 0;
    for (size_t i = 0; i < len && i < 5u; i++) {
        char c = fp[i];
        uint16_t child = trie->nodes[cur].first_child;
        uint16_t found = 0;
        while (child != 0) {
            if (trie->nodes[child].ch == c) {
                found = child;
                break;
            }
            child = trie->nodes[child].next_sibling;
        }
        if (found == 0) break;
        cur = found;
        if (trie->nodes[cur].is_terminal) {
            best_rule = trie->nodes[cur].rule_id;
        }
    }
    return best_rule;
}
