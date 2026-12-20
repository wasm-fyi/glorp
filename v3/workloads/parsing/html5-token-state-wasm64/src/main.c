#include "glorp_shim.h"
#include "entities.h"
#include "tokenizer.h"
#include "corpus.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    EntityTrie trie;
    html5_entity_trie_init(&trie);

    size_t synth_len = 0;
    const char *synth_doc = html5_synth_large_doc(&synth_len);

    uint64_t h = glorp_fnv1a64_init();
    size_t n_docs = html5_corpus_count();

    for (int iter = 0; iter < 4; iter++) {
        for (size_t i = 0; i < n_docs; i++) {
            size_t dlen = 0;
            const char *doc = html5_corpus_doc(i, &dlen);
            Html5Tokenizer tok;
            html5_tokenizer_init(&tok, &trie);
            html5_tokenizer_tokenize(&tok, doc, dlen);
            h = html5_tokenizer_checksum(&tok, h);
        }

        Html5Tokenizer stok;
        html5_tokenizer_init(&stok, &trie);
        html5_tokenizer_tokenize(&stok, synth_doc, synth_len);
        h = html5_tokenizer_checksum(&stok, h);
    }

    return h;
}
