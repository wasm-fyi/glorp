#include "wp.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static const char *const CORPUS[] = {
    "BERT WordPiece tokenizers split unknown subwords greedily using longest-prefix hash lookups!",
    "Pre-tokenization normalizes uppercase letters, punctuation marks, and whitespace boundaries cleanly.",
    "Micro-architectural optimizations like tail-call recursion and relaxed-SIMD dot products accelerate tokenization.",
    "Unsupervised subword representations decompose compound words: tokenization, transformer, unnormalized, and reconstructible.",
    "Unknown symbols like @#$ or overlong tokens trigger fallback handling without leaking heap memory.",
    "In-memory open-addressing vocabularies keep cache misses minimal during multi-batch NLP inference."
};

static WpVocab g_vocab;

uint64_t benchmark(void) {
    glorp_heap_reset();
    wp_vocab_init(&g_vocab);

    uint64_t hash = glorp_fnv1a64_init();
    hash = glorp_fnv1a64_u64(hash, g_vocab.vocab_size);

    char norm_buf[1024];
    uint32_t token_ids[512];
    char recon_buf[1024];

    size_t n_docs = sizeof(CORPUS) / sizeof(CORPUS[0]);
    for (int pass = 0; pass < 8; pass++) {
        for (size_t d = 0; d < n_docs; d++) {
            const char *doc = CORPUS[d];
            size_t doc_len = strlen(doc);
            size_t norm_len = wp_normalize_text_simd(doc, doc_len, norm_buf, sizeof(norm_buf));
            size_t n_tok = wp_tokenize_sequence(&g_vocab, norm_buf, norm_len, token_ids, 512);

            // Reconstruct text from WordPiece tokens (skip [CLS] and [SEP], strip ##)
            size_t rpos = 0;
            for (size_t t = 1; t + 1 < n_tok; t++) {
                uint8_t tlen = 0;
                const char *ts = wp_vocab_token(&g_vocab, token_ids[t], &tlen);
                if (tlen >= 2 && ts[0] == '#' && ts[1] == '#') {
                    if (rpos + (size_t)(tlen - 2) < sizeof(recon_buf)) {
                        memcpy(recon_buf + rpos, ts + 2, tlen - 2);
                        rpos += (size_t)(tlen - 2);
                    }
                } else {
                    if (rpos > 0 && rpos + 1 < sizeof(recon_buf)) {
                        recon_buf[rpos++] = ' ';
                    }
                    if (rpos + tlen < sizeof(recon_buf)) {
                        memcpy(recon_buf + rpos, ts, tlen);
                        rpos += tlen;
                    }
                }
            }

            int32_t emb_dot = wp_pool_embedding_dot(token_ids, n_tok);
            uint64_t tok_h = XXH64(token_ids, n_tok * sizeof(uint32_t), 0x5750544FULL);
            uint64_t rec_h = XXH64(recon_buf, rpos, 0xA1B2C3D4ULL);

            hash = glorp_fnv1a64_u64(hash, (uint64_t)n_tok);
            hash = glorp_fnv1a64_u64(hash, tok_h);
            hash = glorp_fnv1a64_u64(hash, rec_h);
            hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)emb_dot);
        }
    }

    return hash;
}
