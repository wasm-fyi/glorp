#include "sais.h"
#include "glorp_shim.h"

static inline uint8_t comp_base(uint8_t b) {
    switch (b) {
        case 'A': return 'T';
        case 'C': return 'G';
        case 'G': return 'C';
        case 'T': return 'A';
        default:  return 'N';
    }
}

void generate_dna_corpus(uint8_t *buf, int32_t total_len, uint64_t seed) {
    static const uint8_t BASES[4] = {'A', 'C', 'G', 'T'};
    uint64_t rng = seed;

    /* Fill background DNA with varying GC isochores */
    for (int32_t i = 0; i < total_len - 1; i++) {
        rng = glorp_splitmix64(&rng);
        int32_t isochore = (i >> 13) & 3;
        int32_t r = (int32_t)(rng & 1023u);
        uint8_t b;
        if (isochore == 1) {
            /* GC-rich CpG isochore (~60% GC) */
            b = r < 205 ? 'A' : (r < 512 ? 'C' : (r < 819 ? 'G' : 'T'));
        } else if (isochore == 3) {
            /* AT-rich isochore (~62% AT) */
            b = r < 317 ? 'A' : (r < 512 ? 'C' : (r < 707 ? 'G' : 'T'));
        } else {
            b = BASES[r & 3];
        }
        buf[i] = b;
    }

    /* Plant unique inter-chromosome separators and final sentinel 0 */
    int32_t c1 = total_len / 4;
    int32_t c2 = total_len / 2;
    int32_t c3 = (3 * total_len) / 4;
    if (c1 > 0 && c1 < total_len - 1) buf[c1] = 1;
    if (c2 > 0 && c2 < total_len - 1) buf[c2] = 2;
    if (c3 > 0 && c3 < total_len - 1) buf[c3] = 3;
    buf[total_len - 1] = 0;

    /* Generate 4 ancestral transposable repeat templates (ALU/LINE-like, lengths 160..420) */
    uint8_t tmpl[4][420];
    int32_t tmpl_lens[4] = {160, 240, 320, 420};
    for (int f = 0; f < 4; f++) {
        for (int32_t j = 0; j < tmpl_lens[f]; j++) {
            rng = glorp_splitmix64(&rng);
            tmpl[f][j] = BASES[rng & 3];
        }
    }

    /* Scatter 36 copies across chromosomes (forward & inverted with 1-2% divergence) */
    for (int copy = 0; copy < 36; copy++) {
        int f = copy & 3;
        int32_t rlen = tmpl_lens[f];
        rng = glorp_splitmix64(&rng);
        int32_t pos = 64 + (int32_t)(rng % (uint64_t)(total_len - rlen - 128));
        /* Avoid overwriting chromosome separators */
        if ((pos <= c1 && pos + rlen >= c1) ||
            (pos <= c2 && pos + rlen >= c2) ||
            (pos <= c3 && pos + rlen >= c3)) {
            pos += rlen + 16;
            if (pos + rlen >= total_len - 8) continue;
        }

        int inverted = (copy % 3) == 2;
        for (int32_t j = 0; j < rlen; j++) {
            rng = glorp_splitmix64(&rng);
            uint8_t b = inverted ? comp_base(tmpl[f][rlen - 1 - j]) : tmpl[f][j];
            if ((rng & 63u) == 0u && copy > 3) {
                b = BASES[(rng >> 8) & 3];
            }
            buf[pos + j] = b;
        }
    }

    /* Plant short tandem repeats (microsatellites) */
    static const char *STR_UNIT = "CAGTGATC";
    for (int s = 0; s < 6; s++) {
        int32_t base_pos = 1000 + s * (total_len / 7);
        if (base_pos + 128 >= total_len - 8) continue;
        if (buf[base_pos] < 'A') base_pos += 32;
        for (int32_t j = 0; j < 96; j++) {
            if (buf[base_pos + j] < 'A') break;
            buf[base_pos + j] = (uint8_t)STR_UNIT[j & 7];
        }
    }
}
