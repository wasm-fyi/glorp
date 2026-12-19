#include "read_simulator.hpp"
#include "glorp_shim.h"

static uint8_t *gen_truth_locus(uint64_t *st, int32_t len, int32_t locus_idx) {
    uint8_t *s = (uint8_t *)glorp_malloc((size_t)len);
    for (int32_t i = 0; i < len; ) {
        uint64_t r = glorp_splitmix64(st);
        // Include realistic homopolymer runs (~10% of sites) to test indel consensus accuracy
        if ((r & 31u) == 0 && i + 4 <= len) {
            uint8_t b = (uint8_t)((r >> 8) & 3u);
            int32_t run = 3 + (int32_t)((r >> 12) & 1u);
            for (int32_t k = 0; k < run && i < len; k++) s[i++] = b;
        } else {
            s[i++] = (uint8_t)((r + (uint64_t)locus_idx) & 3u);
        }
    }
    return s;
}

static NoisyRead simulate_ont_read(
    uint64_t *st,
    const uint8_t *truth,
    int32_t truth_len,
    int32_t sub_permille,
    int32_t ins_permille,
    int32_t del_permille
) {
    uint8_t *buf = (uint8_t *)glorp_malloc((size_t)(truth_len + 96));
    int32_t len = 0;
    for (int32_t i = 0; i < truth_len; ) {
        uint64_t r = glorp_splitmix64(st) % 1000u;
        if ((int32_t)r < sub_permille) {
            buf[len++] = (uint8_t)((truth[i] + 1 + (r % 3)) & 3u);
            i++;
        } else if ((int32_t)r < sub_permille + ins_permille) {
            buf[len++] = truth[i];
            buf[len++] = (uint8_t)(glorp_splitmix64(st) & 3u);
            i++;
        } else if ((int32_t)r < sub_permille + ins_permille + del_permille) {
            i++; // delete 1 base
        } else {
            buf[len++] = truth[i++];
        }
    }
    return NoisyRead{buf, len, 1u};
}

PoaCorpus generate_poa_corpus(uint64_t seed) {
    uint64_t st = seed;
    static constexpr int32_t N_LOCI = 6;
    LocusReadSet *loci = (LocusReadSet *)glorp_malloc((size_t)N_LOCI * sizeof(LocusReadSet));

    const int32_t locus_lens[N_LOCI] = {180, 210, 230, 195, 240, 220};
    const int32_t read_cnts[N_LOCI]  = {12,  14,  12,  15,  12,  14};

    for (int32_t l = 0; l < N_LOCI; l++) {
        int32_t tlen = locus_lens[l];
        int32_t nr = read_cnts[l];
        uint8_t *truth = gen_truth_locus(&st, tlen, l);
        NoisyRead *reads = (NoisyRead *)glorp_malloc((size_t)nr * sizeof(NoisyRead));
        // Mix of ~7% to ~11% noisy ONT/PacBio amplicon reads
        int32_t sub_pm = 35 + (l % 3) * 8;
        int32_t ins_pm = 24 + (l % 2) * 8;
        int32_t del_pm = 24 + ((l + 1) % 2) * 8;
        for (int32_t k = 0; k < nr; k++) {
            reads[k] = simulate_ont_read(&st, truth, tlen, sub_pm, ins_pm, del_pm);
            reads[k].weight = (k % 4 == 0) ? 2u : 1u;
        }
        loci[l] = LocusReadSet{truth, tlen, reads, nr};
    }

    return PoaCorpus{loci, N_LOCI};
}

int32_t compute_edit_distance(const uint8_t *a, int32_t la, const uint8_t *b, int32_t lb) {
    int32_t *prev = (int32_t *)glorp_malloc((size_t)(lb + 1) * sizeof(int32_t));
    int32_t *curr = (int32_t *)glorp_malloc((size_t)(lb + 1) * sizeof(int32_t));
    for (int32_t j = 0; j <= lb; j++) prev[j] = j;
    for (int32_t i = 1; i <= la; i++) {
        curr[0] = i;
        for (int32_t j = 1; j <= lb; j++) {
            int32_t sub = prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
            int32_t del = prev[j] + 1;
            int32_t ins = curr[j - 1] + 1;
            int32_t m = sub < del ? sub : del;
            curr[j] = m < ins ? m : ins;
        }
        int32_t *tmp = prev; prev = curr; curr = tmp;
    }
    int32_t dist = prev[lb];
    glorp_free(prev);
    glorp_free(curr);
    return dist;
}
