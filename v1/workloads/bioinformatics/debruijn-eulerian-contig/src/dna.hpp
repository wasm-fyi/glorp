#ifndef DEBRUIJN_DNA_HPP
#define DEBRUIJN_DNA_HPP

#include <stdint.h>
#include <stddef.h>
#include "arena.hpp"

namespace dbg {

constexpr uint32_t K = 25u;
constexpr uint32_t K_MINUS_1 = K - 1u;
constexpr uint64_t KMER_MASK = (1ULL << (2u * K)) - 1ULL;       /* 50 bits */
constexpr uint64_t NODE_MASK = (1ULL << (2u * K_MINUS_1)) - 1ULL; /* 48 bits */

/* 2-bit DNA alphabet: A=0, C=1, G=2, T=3 */
inline uint8_t base_comp(uint8_t b) noexcept {
    return static_cast<uint8_t>((b ^ 3u) & 3u);
}

inline uint64_t kmer_push_right(uint64_t kmer, uint8_t base) noexcept {
    return ((kmer << 2) | static_cast<uint64_t>(base & 3u)) & KMER_MASK;
}

inline uint64_t kmer_push_left(uint64_t kmer, uint8_t base) noexcept {
    return (kmer >> 2) | (static_cast<uint64_t>(base & 3u) << (2u * K_MINUS_1));
}

inline uint64_t kmer_prefix(uint64_t kmer) noexcept {
    return kmer >> 2;
}

inline uint64_t kmer_suffix(uint64_t kmer) noexcept {
    return kmer & NODE_MASK;
}

inline uint8_t kmer_first_base(uint64_t kmer) noexcept {
    return static_cast<uint8_t>((kmer >> (2u * K_MINUS_1)) & 3u);
}

inline uint8_t kmer_last_base(uint64_t kmer) noexcept {
    return static_cast<uint8_t>(kmer & 3u);
}

/* Bit-parallel 2-bit reverse complement of a len-base packed word (1 <= len <= 32). */
inline uint64_t revcomp_2bit(uint64_t x, uint32_t len = K) noexcept {
    x = ~x;
    x = ((x & 0x3333333333333333ULL) << 2)  | ((x >> 2)  & 0x3333333333333333ULL);
    x = ((x & 0x0F0F0F0F0F0F0F0FULL) << 4)  | ((x >> 4)  & 0x0F0F0F0F0F0F0F0FULL);
    x = ((x & 0x00FF00FF00FF00FFULL) << 8)  | ((x >> 8)  & 0x00FF00FF00FF00FFULL);
    x = ((x & 0x0000FFFF0000FFFFULL) << 16) | ((x >> 16) & 0x0000FFFF0000FFFFULL);
    x = (x << 32) | (x >> 32);
    return x >> (64u - 2u * len);
}

inline uint64_t kmer_canonical(uint64_t kmer) noexcept {
    uint64_t rc = revcomp_2bit(kmer, K);
    return kmer < rc ? kmer : rc;
}

/* 2-bit packed DNA sequence (4 bases per byte, LSB-first; unused top bits zeroed). */
struct DnaSeq {
    Vec<uint8_t> bytes;
    uint32_t len = 0;

    DnaSeq() noexcept = default;
    DnaSeq(DnaSeq&&) noexcept = default;
    DnaSeq& operator=(DnaSeq&&) noexcept = default;
    DnaSeq(const DnaSeq&) = delete;
    DnaSeq& operator=(const DnaSeq&) = delete;

    void clear() noexcept {
        bytes.clear();
        len = 0;
    }

    void reserve_bases(uint32_t cap_bases) noexcept {
        bytes.reserve((cap_bases + 3u) >> 2);
    }

    void push_base(uint8_t b) noexcept {
        uint32_t idx = len >> 2;
        uint32_t shift = (len & 3u) << 1;
        if (shift == 0u) {
            bytes.push_back(static_cast<uint8_t>(b & 3u));
        } else {
            bytes[idx] = static_cast<uint8_t>(bytes[idx] | ((b & 3u) << shift));
        }
        ++len;
    }

    uint8_t get(uint32_t pos) const noexcept {
        return static_cast<uint8_t>((bytes[pos >> 2] >> ((pos & 3u) << 1)) & 3u);
    }

    void set(uint32_t pos, uint8_t b) noexcept {
        uint32_t idx = pos >> 2;
        uint32_t shift = (pos & 3u) << 1;
        uint8_t mask = static_cast<uint8_t>(~(3u << shift));
        bytes[idx] = static_cast<uint8_t>((bytes[idx] & mask) | ((b & 3u) << shift));
    }

    void append_kmer(uint64_t kmer, uint32_t k = K) noexcept {
        reserve_bases(len + k);
        for (uint32_t i = 0; i < k; ++i) {
            uint32_t shift = 2u * (k - 1u - i);
            push_base(static_cast<uint8_t>((kmer >> shift) & 3u));
        }
    }

    void append_slice(const DnaSeq& src, uint32_t start, uint32_t count) noexcept {
        reserve_bases(len + count);
        for (uint32_t i = 0; i < count; ++i) {
            push_base(src.get(start + i));
        }
    }

    DnaSeq clone() const noexcept {
        DnaSeq out;
        out.len = len;
        out.bytes.reserve(bytes.size());
        for (uint32_t i = 0; i < bytes.size(); ++i) {
            out.bytes.push_back(bytes[i]);
        }
        return out;
    }

    DnaSeq revcomp() const noexcept {
        DnaSeq out;
        out.reserve_bases(len);
        for (uint32_t i = len; i > 0u; --i) {
            out.push_base(base_comp(get(i - 1u)));
        }
        return out;
    }

    uint64_t extract_kmer(uint32_t pos) const noexcept {
        uint64_t v = 0;
        for (uint32_t i = 0; i < K; ++i) {
            v = (v << 2) | static_cast<uint64_t>(get(pos + i));
        }
        return v;
    }

    uint32_t gc_count() const noexcept {
        uint32_t gc = 0;
        for (uint32_t i = 0; i < len; ++i) {
            uint8_t b = get(i);
            if (b == 1u || b == 2u) ++gc;
        }
        return gc;
    }
};

int compare_seq(const DnaSeq& a, const DnaSeq& b) noexcept;

struct DatasetConfig {
    uint64_t seed;
    uint32_t genome_len;
    bool circular;
    uint32_t num_repeats;
    uint32_t repeat_len;
    uint32_t num_snps;
    uint32_t num_indels;
    uint32_t num_gc_islands;
    uint32_t read_len;
    uint32_t coverage_depth;
    uint32_t err_rate_ppm;
    uint32_t num_hotspots;
    uint32_t num_chimeras;
};

struct SimulatedDataset {
    DnaSeq reference;
    bool circular = false;
    Vec<DnaSeq> reads;
    uint32_t total_errors_injected = 0;
};

SimulatedDataset simulate_dataset(const DatasetConfig& cfg) noexcept;

} // namespace dbg

#endif // DEBRUIJN_DNA_HPP
