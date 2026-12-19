#include "ctc.h"
#include <math.h>
#include <string.h>

static const char VOCAB_CHARS[CTC_VOCAB] = {
    '_', ' ', 'a', 'b', 'c', 'd', 'e', 'f',
    'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n',
    'o', 'p', 'q', 'r', 's', 't', 'u', 'v',
    'w', 'x', 'y', 'z', '\'', '.', ',', '-'
};

char ctc_id_to_char(uint8_t id) {
    return (id < CTC_VOCAB) ? VOCAB_CHARS[id] : '?';
}

uint8_t ctc_char_to_id(char c) {
    for (uint8_t i = 1; i < CTC_VOCAB; i++) {
        if (VOCAB_CHARS[i] == c) return i;
    }
    return 1; // space fallback
}

void ctc_init_lm(CharLm *lm) {
    // Baseline uniform-ish negative log-prob prior
    for (int i = 0; i < CTC_VOCAB; i++) {
        for (int j = 0; j < CTC_VOCAB; j++) {
            lm->lm_bigram[i][j] = -3.4f;
        }
    }
    // Train character bigram counts on representative English text
    static const char *TRAIN_TEXT =
        "the quick brown fox jumps over the lazy dog "
        "speech recognition decodes acoustic frames with prefix beam search "
        "merging duplicate paths and blank transitions cleanly "
        "neural networks produce spiky probabilities across vocabulary tokens "
        "language models boost likely character bigrams and word boundaries ";

    uint32_t counts[CTC_VOCAB][CTC_VOCAB];
    uint32_t row_sum[CTC_VOCAB];
    memset(counts, 0, sizeof(counts));
    memset(row_sum, 0, sizeof(row_sum));

    uint8_t prev = 1;
    for (const char *p = TRAIN_TEXT; *p; p++) {
        uint8_t cur = ctc_char_to_id(*p);
        counts[prev][cur] += 4;
        row_sum[prev] += 4;
        prev = cur;
    }
    for (int i = 1; i < CTC_VOCAB; i++) {
        float denom = (float)(row_sum[i] + CTC_VOCAB);
        for (int j = 1; j < CTC_VOCAB; j++) {
            lm->lm_bigram[i][j] = logf((float)(counts[i][j] + 1) / denom);
        }
        lm->lm_bigram[i][CTC_BLANK] = 0.0f;
    }
    for (int j = 1; j < CTC_VOCAB; j++) {
        lm->lm_bigram[0][j] = -1.5f;
    }
}

static uint8_t confusable_char(uint8_t ch, uint64_t *rng) {
    uint32_t r = (uint32_t)(glorp_splitmix64(rng) % 4ULL);
    if (ch == ctc_char_to_id('b')) return ctc_char_to_id(r == 0 ? 'p' : 'd');
    if (ch == ctc_char_to_id('d')) return ctc_char_to_id(r == 0 ? 't' : 'b');
    if (ch == ctc_char_to_id('m')) return ctc_char_to_id('n');
    if (ch == ctc_char_to_id('n')) return ctc_char_to_id('m');
    if (ch == ctc_char_to_id('e')) return ctc_char_to_id(r == 0 ? 'i' : 'a');
    if (ch == ctc_char_to_id('s')) return ctc_char_to_id('z');
    return (uint8_t)(1 + (glorp_splitmix64(rng) % (CTC_VOCAB - 1)));
}

AcousticSeq *ctc_synthesize_utterance(const char *target_text, uint64_t seed) {
    uint64_t rng = seed;
    int32_t text_len = (int32_t)strlen(target_text);
    // Allocate ~3 frames per character (lead blank + emission frames + separator blank on repeats)
    int32_t max_T = text_len * 4 + 8;
    uint8_t *frame_sym = (uint8_t *)glorp_malloc((size_t)max_T);
    int32_t T = 0;

    frame_sym[T++] = CTC_BLANK;
    uint8_t prev_id = 0;
    for (int32_t i = 0; i < text_len; i++) {
        uint8_t cid = ctc_char_to_id(target_text[i]);
        if (cid == prev_id) {
            // CTC requires at least one blank separating repeated characters
            frame_sym[T++] = CTC_BLANK;
        }
        int32_t hold = 1 + (int32_t)(glorp_splitmix64(&rng) % 2ULL);
        for (int32_t h = 0; h < hold; h++) {
            frame_sym[T++] = cid;
        }
        if ((glorp_splitmix64(&rng) % 3ULL) == 0ULL) {
            frame_sym[T++] = CTC_BLANK;
        }
        prev_id = cid;
    }
    frame_sym[T++] = CTC_BLANK;

    AcousticSeq *seq = (AcousticSeq *)glorp_malloc(sizeof(AcousticSeq));
    seq->T = T;
    seq->logits = (float *)glorp_malloc((size_t)(T * CTC_VOCAB) * sizeof(float));
    seq->log_probs = (float *)glorp_malloc((size_t)(T * CTC_VOCAB) * sizeof(float));

    for (int32_t t = 0; t < T; t++) {
        float *row = &seq->logits[t * CTC_VOCAB];
        uint8_t gold = frame_sym[t];
        uint8_t conf = confusable_char(gold, &rng);
        for (int v = 0; v < CTC_VOCAB; v++) {
            int32_t q = (int32_t)(glorp_splitmix64(&rng) % 21ULL) - 10;
            row[v] = -2.5f + (float)q * 0.08f;
        }
        if (gold == CTC_BLANK) {
            row[CTC_BLANK] = 3.2f;
            if (t > 0 && frame_sym[t - 1] != CTC_BLANK) {
                row[frame_sym[t - 1]] = 1.6f; // trailing tail probability
            }
        } else {
            // Make some frames ambiguous between gold, confusable, and blank
            uint32_t amb = (uint32_t)(glorp_splitmix64(&rng) % 10ULL);
            if (amb < 2u) {
                row[gold] = 2.4f;
                row[conf] = 2.0f;
                row[CTC_BLANK] = 1.5f;
            } else if (amb == 2u) {
                row[gold] = 2.1f;
                row[CTC_BLANK] = 2.3f; // blank slightly spikes so beam merging shines!
            } else {
                row[gold] = 3.6f;
                row[CTC_BLANK] = 0.8f;
            }
        }
    }
    return seq;
}
