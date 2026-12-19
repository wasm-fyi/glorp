#ifndef CORPUS_HPP
#define CORPUS_HPP

#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"

namespace gotoh {

inline void synth_viral_pair(
    uint64_t seed,
    char *seq_a, size_t max_a, size_t &out_a,
    char *seq_b, size_t target_b,
    bool semi_global_slice) {
    static constexpr char BASES[4] = {'A', 'C', 'G', 'T'};
    uint64_t rng = seed;

    // Generate ancestral viral genome segment B
    for (size_t i = 0; i < target_b; ++i) {
        seq_b[i] = BASES[glorp_splitmix64(&rng) & 3ULL];
    }

    size_t start_b = semi_global_slice ? (target_b / 5) : 0;
    size_t end_b = semi_global_slice ? (target_b - target_b / 5) : target_b;
    size_t pos_a = 0;

    for (size_t j = start_b; j < end_b && pos_a + 12 < max_a;) {
        uint64_t r = glorp_splitmix64(&rng) % 100ULL;
        if (r < 78ULL) {
            // Conserved nucleotide
            seq_a[pos_a++] = seq_b[j++];
        } else if (r < 87ULL) {
            // Transition or transversion substitution
            char orig = seq_b[j++];
            uint64_t alt = glorp_splitmix64(&rng);
            char mutated = orig;
            if ((alt & 3ULL) == 0ULL) {
                // Transversion
                mutated = (orig == 'A' || orig == 'G')
                    ? ((alt & 4ULL) ? 'C' : 'T')
                    : ((alt & 4ULL) ? 'A' : 'G');
            } else {
                // Transition
                switch (orig) {
                case 'A': mutated = 'G'; break;
                case 'G': mutated = 'A'; break;
                case 'C': mutated = 'T'; break;
                default:  mutated = 'C'; break;
                }
            }
            seq_a[pos_a++] = mutated;
        } else if (r < 93ULL) {
            // Viral deletion of 2..8 bases in A (skip in B)
            size_t del_len = 2 + static_cast<size_t>(glorp_splitmix64(&rng) % 7ULL);
            j += del_len;
        } else {
            // Viral insertion of 2..7 bases in A
            size_t ins_len = 2 + static_cast<size_t>(glorp_splitmix64(&rng) % 6ULL);
            for (size_t k = 0; k < ins_len && pos_a < max_a; ++k) {
                seq_a[pos_a++] = BASES[glorp_splitmix64(&rng) & 3ULL];
            }
        }
    }
    out_a = pos_a;
}

} // namespace gotoh

#endif // CORPUS_HPP
