#include "contig_gen.hpp"

namespace contig {

static inline uint32_t next_rng(uint64_t& s) {
    s = s * 6364136223846793005ULL + 1442695040888963407ULL;
    return static_cast<uint32_t>(s >> 32);
}

static char weighted_base(uint32_t r, uint32_t gc_pct) {
    uint32_t x = r % 100U;
    uint32_t half_gc = gc_pct / 2U;
    uint32_t at_pct = 100U - gc_pct;
    uint32_t half_at = at_pct / 2U;
    if (x < half_at) return 'A';
    if (x < at_pct) return 'T';
    if (x < at_pct + half_gc) return 'C';
    return 'G';
}

void generate_bacterial_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel) {
    if (len_with_sentinel == 0) return;
    size_t n = len_with_sentinel - 1;
    uint64_t rng = seed;
    for (size_t i = 0; i < n; ++i) {
        out[i] = static_cast<uint8_t>(weighted_base(next_rng(rng), 52U));
    }
    // Insert conserved CRISPR-like direct repeats and spacers
    static const char kRepeat[] = "GTTTTAGAGCTATGCTGTTTTGAATGGTCCCAAAAC";
    constexpr size_t kRepLen = sizeof(kRepeat) - 1;
    for (size_t pos = 180; pos + kRepLen < n; pos += 310) {
        for (size_t j = 0; j < kRepLen; ++j) {
            out[pos + j] = static_cast<uint8_t>(kRepeat[j]);
        }
    }
    out[n] = '$';
}

void generate_eukaryotic_repeat_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel) {
    if (len_with_sentinel == 0) return;
    size_t n = len_with_sentinel - 1;
    uint64_t rng = seed;
    size_t i = 0;
    while (i < n) {
        uint32_t mode = next_rng(rng) % 100U;
        if (mode < 14U && i + 48 < n) {
            // Microsatellite CAG / AT tandem repeats
            const char* motif = ((next_rng(rng) & 1U) == 0U) ? "CAGCAGCAG" : "ATATAT";
            size_t mlen = ((motif[0] == 'C') ? 9U : 6U);
            size_t reps = 3U + (next_rng(rng) % 5U);
            for (size_t r = 0; r < reps && i + mlen <= n; ++r) {
                for (size_t j = 0; j < mlen; ++j) {
                    out[i++] = static_cast<uint8_t>(motif[j]);
                }
            }
        } else if (mode < 26U && i + 128 < n) {
            // GC-rich CpG island segment
            for (size_t j = 0; j < 120 && i < n; ++j) {
                out[i++] = static_cast<uint8_t>(weighted_base(next_rng(rng), 68U));
            }
        } else {
            out[i++] = static_cast<uint8_t>(weighted_base(next_rng(rng), 39U));
        }
    }
    out[n] = '$';
}

void generate_transposon_mosaic_contig(uint64_t seed, uint8_t* out, size_t len_with_sentinel) {
    if (len_with_sentinel == 0) return;
    size_t n = len_with_sentinel - 1;
    uint64_t rng = seed;
    for (size_t i = 0; i < n; ++i) {
        out[i] = static_cast<uint8_t>(weighted_base(next_rng(rng), 48U));
    }
    // Create a 280bp mobile element prototype and copy mutated copies across contig
    uint8_t proto[280];
    for (size_t i = 0; i < sizeof(proto); ++i) {
        proto[i] = static_cast<uint8_t>(weighted_base(next_rng(rng), 56U));
    }
    for (size_t copy = 0; copy < 14; ++copy) {
        size_t off = (copy * 560U + 96U);
        if (off + sizeof(proto) >= n) break;
        for (size_t j = 0; j < sizeof(proto); ++j) {
            uint8_t b = proto[j];
            if ((next_rng(rng) % 45U) == 0U) {
                b = static_cast<uint8_t>(weighted_base(next_rng(rng), 50U));
            }
            out[off + j] = b;
        }
    }
    out[n] = '$';
}

void reverse_complement_contig(const uint8_t* src, uint8_t* dst, size_t len_with_sentinel) {
    if (len_with_sentinel == 0) return;
    size_t n = len_with_sentinel - 1;
    for (size_t i = 0; i < n; ++i) {
        uint8_t c = src[n - 1 - i];
        switch (c) {
            case 'A': dst[i] = 'T'; break;
            case 'T': dst[i] = 'A'; break;
            case 'C': dst[i] = 'G'; break;
            case 'G': dst[i] = 'C'; break;
            default:  dst[i] = c;   break;
        }
    }
    dst[n] = '$';
}

} // namespace contig
