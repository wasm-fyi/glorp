#include "rna_corpus.hpp"
#include "turner2004.hpp"
#include "glorp_shim.h"
#include <string.h>

static uint8_t *encode_rna_str(const char *s, int32_t *out_len) {
    int32_t len = (int32_t)strlen(s);
    uint8_t *b = (uint8_t *)glorp_malloc((size_t)len);
    for (int32_t i = 0; i < len; i++) {
        switch (s[i]) {
            case 'A': case 'a': b[i] = RNA_A; break;
            case 'C': case 'c': b[i] = RNA_C; break;
            case 'G': case 'g': b[i] = RNA_G; break;
            case 'U': case 'u': case 'T': case 't': b[i] = RNA_U; break;
            default: b[i] = RNA_N; break;
        }
    }
    *out_len = len;
    return b;
}

static uint8_t wc_comp(uint8_t b, uint64_t *st) {
    uint64_t r = glorp_splitmix64(st);
    // ~12% G-U wobble pairs for realistic RNA thermodynamics
    if (b == RNA_G && (r & 7u) == 0) return RNA_U;
    if (b == RNA_U && (r & 7u) == 0) return RNA_G;
    switch (b) {
        case RNA_A: return RNA_U;
        case RNA_U: return RNA_A;
        case RNA_C: return RNA_G;
        case RNA_G: return RNA_C;
        default: return RNA_A;
    }
}

// Synthesizes a structured multidomain RNA with genuine stems, GNRA/UNCG tetraloops,
// asymmetric bulges, internal loops, and multibranch junctions.
static uint8_t *gen_structured_rna(uint64_t *st, int32_t len, int32_t n_arms) {
    uint8_t *seq = (uint8_t *)glorp_malloc((size_t)len);
    for (int32_t i = 0; i < len; i++) {
        seq[i] = (uint8_t)(1u + (glorp_splitmix64(st) & 3u));
    }

    // Outer closing stem (6-8 bp) creating a multibranch junction when n_arms >= 2
    int32_t outer_stem = 6 + (int32_t)(glorp_splitmix64(st) % 3u);
    for (int32_t k = 0; k < outer_stem && k * 2 + 12 < len; k++) {
        uint8_t b = (k % 3 == 0) ? RNA_G : ((k % 3 == 1) ? RNA_C : (uint8_t)(1u + (glorp_splitmix64(st) & 3u)));
        seq[k] = b;
        seq[len - 1 - k] = wc_comp(b, st);
    }

    // Partition interior into `n_arms` hairpins/stem-loops with internal loops & bulges
    int32_t inner_start = outer_stem + 2;
    int32_t inner_end = len - outer_stem - 2;
    int32_t avail = inner_end - inner_start;
    if (n_arms > 0 && avail > n_arms * 16) {
        int32_t arm_span = avail / n_arms;
        for (int32_t a = 0; a < n_arms; a++) {
            int32_t lo = inner_start + a * arm_span + 1;
            int32_t hi = lo + arm_span - 3;
            int32_t stem_len = (hi - lo - 6) / 2;
            if (stem_len > 14) stem_len = 14;
            for (int32_t k = 0; k < stem_len; k++) {
                // Inject a 1-nt bulge or 2x2 internal loop partway up the stem
                if (k == stem_len / 2) {
                    seq[lo + k] = RNA_G;
                    seq[hi - k] = RNA_A; // sheared GA internal mismatch
                    continue;
                }
                uint8_t b = (uint8_t)(1u + (glorp_splitmix64(st) & 3u));
                seq[lo + k] = b;
                seq[hi - k] = wc_comp(b, st);
            }
            // Plant a conserved GNRA or UNCG tetraloop at the apex of the arm
            int32_t mid = lo + stem_len;
            if (mid + 5 <= hi) {
                if ((a & 1) == 0) {
                    seq[mid - 1] = RNA_C;
                    seq[mid + 0] = RNA_G;
                    seq[mid + 1] = RNA_A;
                    seq[mid + 2] = RNA_A;
                    seq[mid + 3] = RNA_A;
                    seq[mid + 4] = RNA_G;
                } else {
                    seq[mid - 1] = RNA_C;
                    seq[mid + 0] = RNA_U;
                    seq[mid + 1] = RNA_U;
                    seq[mid + 2] = RNA_C;
                    seq[mid + 3] = RNA_G;
                    seq[mid + 4] = RNA_G;
                }
            }
        }
    }

    return seq;
}

RnaCorpus build_rna_corpus(uint64_t seed) {
    uint64_t st = seed;
    static constexpr int32_t N_SEQS = 7;
    RnaSequence *seqs = (RnaSequence *)glorp_malloc((size_t)N_SEQS * sizeof(RnaSequence));

    // 1. Canonical Yeast tRNA-Phe (76 nt, real biological sequence)
    const char *trna_phe =
        "GCGGAUUUAGCUCAGUUGGGAGAGCGCCAGACUGAAGAUCUGGAGGUCCUGUGUUCGAUCCACAGAAUUCGCACCA";
    seqs[0].name = "yeast-tRNA-Phe";
    seqs[0].bases = encode_rna_str(trna_phe, &seqs[0].len);

    // 2. E. coli 5S rRNA (120 nt, real biological sequence)
    const char *ecoli_5s =
        "UGCCUGGCGGCCGUAGCGCGGUGGUCCCACCUGACCCCAUGCCGAACUCAGAAGUGAAACGCCGUAGCGCCGAUGGUAGUGUGGGGUCUCCCCAUGCGAGAGUAGGGAACUGCCAGGCAU";
    seqs[1].name = "ecoli-5S-rRNA";
    seqs[1].bases = encode_rna_str(ecoli_5s, &seqs[1].len);

    // 3. Purine riboswitch aptamer-like 3-way junction (136 nt)
    seqs[2].name = "purine-riboswitch-3way";
    seqs[2].len = 136;
    seqs[2].bases = gen_structured_rna(&st, 136, 3);

    // 4. Bacterial SRP 4.5S / 7S extended imperfect stem-loop (148 nt)
    seqs[3].name = "srp-rna-imperfect-stem";
    seqs[3].len = 148;
    seqs[3].bases = gen_structured_rna(&st, 148, 1);

    // 5. Catalytic ribozyme 4-way multibranch core (164 nt)
    seqs[4].name = "ribozyme-4way-core";
    seqs[4].len = 164;
    seqs[4].bases = gen_structured_rna(&st, 164, 4);

    // 6. Viral 5'-UTR stem-loop attenuator domain (180 nt)
    seqs[5].name = "viral-utr-domain";
    seqs[5].len = 180;
    seqs[5].bases = gen_structured_rna(&st, 180, 3);

    // 7. Structured IRES-like 5-arm multidomain RNA (196 nt)
    seqs[6].name = "ires-multidomain-fold";
    seqs[6].len = 196;
    seqs[6].bases = gen_structured_rna(&st, 196, 5);

    return RnaCorpus{seqs, N_SEQS};
}
