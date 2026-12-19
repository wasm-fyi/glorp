#include "ctc.h"
#include "xxhash.h"

static const char *UTTERANCES[4] = {
    "the quick brown fox jumps over lazy dogs",
    "prefix beam search merges blank paths cleanly",
    "speech frames decode into coherent text strings",
    "character bigrams guide acoustic ambiguity"
};

uint64_t benchmark(void) {
    glorp_heap_reset();

    CharLm lm;
    ctc_init_lm(&lm);

    uint64_t h = 0xCBF29CE484222325ULL;

    for (int u = 0; u < 4; u++) {
        AcousticSeq *seq = ctc_synthesize_utterance(UTTERANCES[u], 0xC7C00001ULL + (uint64_t)u * 0x9E3779B9ULL);
        compute_frame_log_softmax(seq);

        // Pure acoustic CTC check (lm_weight = 0.0f): beam total acoustic prob must >= greedy path prob
        if (u == 0) {
            CtcDecodeResult pure = ctc_prefix_beam_search(seq, &lm, 16, 10, 0.0f);
            if (pure.beam_acoustic_score + 1e-3f < pure.greedy_score) {
                __builtin_trap();
            }
            uint64_t pbuf[4] = {
                (uint64_t)pure.len,
                (uint64_t)pure.merges,
                (uint64_t)(int64_t)(pure.beam_acoustic_score * 10000.0f),
                pure.prefix_hash
            };
            h = XXH64(pbuf, sizeof(pbuf), h);
        }

        CtcDecodeResult res = ctc_prefix_beam_search(seq, &lm, 16, 10, 0.35f);
        h = XXH64(res.text, (size_t)res.len, h);
        uint64_t meta[6] = {
            (uint64_t)seq->T,
            (uint64_t)res.len,
            (uint64_t)res.merges,
            (uint64_t)res.trie_nodes,
            (uint64_t)(int64_t)(res.beam_total_score * 10000.0f),
            res.prefix_hash
        };
        h = XXH64(meta, sizeof(meta), h);
    }

    return h;
}
