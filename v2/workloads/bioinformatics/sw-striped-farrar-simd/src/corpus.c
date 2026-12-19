#include "sw_farrar.h"
#include "glorp_shim.h"

void sw_synth_seq(uint64_t *rng, uint8_t *dst, int32_t len, int32_t alpha) {
    for (int32_t i = 0; i < len; i++) {
        uint64_t r = glorp_splitmix64(rng);
        if (alpha == 5) {
            dst[i] = ((r & 63u) == 0u) ? 4 : (uint8_t)((r >> 2) & 3u);
        } else {
            dst[i] = (uint8_t)(r % (uint64_t)alpha);
        }
    }
}

/* Plant a homologous motif from `query` into `target` with SNPs & indels */
void sw_plant_homolog(
    uint64_t *rng,
    const uint8_t *query, int32_t q_off, int32_t q_span,
    uint8_t *target, int32_t t_off, int32_t t_cap,
    int32_t alpha
) {
    int32_t qi = q_off;
    int32_t ti = t_off;
    int32_t q_end = q_off + q_span;
    while (qi < q_end && ti < t_cap) {
        uint64_t roll = glorp_splitmix64(rng) % 100u;
        if (roll < 5u) {
            /* 1-residue deletion in target */
            qi++;
        } else if (roll < 10u) {
            /* 1-residue insertion in target */
            target[ti++] = (uint8_t)(glorp_splitmix64(rng) % (uint64_t)(alpha == 5 ? 4 : alpha));
        } else if (roll < 20u) {
            /* Substitution */
            uint8_t b = query[qi++];
            target[ti++] = (uint8_t)((b + 1u + (glorp_splitmix64(rng) % (uint64_t)(alpha - 1))) % (uint64_t)alpha);
        } else {
            target[ti++] = query[qi++];
        }
    }
}
