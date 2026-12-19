#include "sw.h"
#include "glorp_shim.h"

static const char AA20[20] = {
    'A','R','N','D','C','Q','E','G','H','I',
    'L','K','M','F','P','S','T','W','Y','V'
};

static char pick_conservative_aa(char orig, uint64_t r) {
    for (int tries = 0; tries < 20; tries++) {
        char cand = AA20[(r + (uint64_t)tries) % 20u];
        if (cand != orig && blosum62_score((uint8_t)orig, (uint8_t)cand) >= 0) {
            return cand;
        }
    }
    return orig;
}

void generate_protein_pairs(ProteinPair *pairs, char *arena) {
    uint64_t rng = 0xB1050462DEADBEEFULL;
    int32_t offset = 0;

    for (int p = 0; p < NUM_PAIRS; p++) {
        int32_t qlen = 150 + (p % 5) * 20;
        int32_t tlen = 155 + ((p * 3) % 5) * 20;

        char *q = arena + offset;
        offset += qlen + 1;
        char *t = arena + offset;
        offset += tlen + 1;

        /* Ancestral conserved core (~105 residues) flanked by unrelated N/C termini */
        char core[120];
        int32_t core_len = 96 + (p & 3) * 6;
        for (int32_t i = 0; i < core_len; i++) {
            rng = glorp_splitmix64(&rng);
            core[i] = AA20[rng % 20u];
        }

        /* Build query: [N-flank] + [core] + [C-flank] */
        int32_t q_flank = 18 + (p & 7) * 3;
        for (int32_t i = 0; i < qlen; i++) {
            rng = glorp_splitmix64(&rng);
            if (i >= q_flank && i < q_flank + core_len) {
                q[i] = core[i - q_flank];
            } else {
                q[i] = AA20[rng % 20u];
            }
        }
        q[qlen] = '\0';

        /* Build target with diverged core (conservative/radical mutations + 2 small indels) */
        int32_t t_flank = 22 + ((p * 3) & 7) * 2;
        for (int32_t i = 0; i < t_flank; i++) {
            rng = glorp_splitmix64(&rng);
            t[i] = AA20[rng % 20u];
        }
        int32_t ti = t_flank;
        for (int32_t ci = 0; ci < core_len && ti < tlen - 4; ci++) {
            rng = glorp_splitmix64(&rng);
            /* Periodic deletion in target */
            if (ci == 34 || ci == 35) continue;
            /* Periodic insertion in target */
            if (ci == 68 && ti + 2 < tlen) {
                t[ti++] = AA20[(rng >> 8) % 20u];
                t[ti++] = AA20[(rng >> 16) % 20u];
            }
            uint32_t m = (uint32_t)(rng & 31u);
            if (m < 5u) {
                t[ti++] = pick_conservative_aa(core[ci], rng >> 5);
            } else if (m == 5u) {
                t[ti++] = AA20[(rng >> 10) % 20u];
            } else {
                t[ti++] = core[ci];
            }
        }
        while (ti < tlen) {
            rng = glorp_splitmix64(&rng);
            t[ti++] = AA20[rng % 20u];
        }
        t[tlen] = '\0';

        pairs[p].query = q;
        pairs[p].qlen = qlen;
        pairs[p].target = t;
        pairs[p].tlen = tlen;
    }
}
