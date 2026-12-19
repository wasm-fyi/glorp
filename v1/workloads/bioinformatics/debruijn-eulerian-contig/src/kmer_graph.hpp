#ifndef DEBRUIJN_KMER_GRAPH_HPP
#define DEBRUIJN_KMER_GRAPH_HPP

#include <stdint.h>
#include <stddef.h>
#include "arena.hpp"
#include "dna.hpp"

namespace dbg {

uint64_t hash_bytes_xxh3(const void* data, size_t len) noexcept;
uint64_t hash_u64_xxh3(uint64_t val) noexcept;

struct KmerEntry {
    static constexpr uint64_t EMPTY_KEY = ~0ULL;

    uint64_t kmer;
    uint32_t count;
    uint8_t in_mask;   /* 4-bit mask of incoming bases (A,C,G,T) */
    uint8_t out_mask;  /* 4-bit mask of outgoing bases (A,C,G,T) */
    uint8_t state;     /* 0=inactive, 1=active, 2=visited */
    uint8_t pad;
};

struct KmerGraphStats {
    uint32_t raw_distinct_kmers = 0;
    uint32_t filtered_noise_kmers = 0;
    uint32_t active_kmers = 0;
    uint32_t branching_nodes = 0;
    uint32_t dead_end_nodes = 0;
    uint32_t mean_cov_x100 = 0;
};

class KmerGraph {
public:
    KmerGraph() noexcept = default;
    ~KmerGraph() noexcept;

    KmerGraph(const KmerGraph&) = delete;
    KmerGraph& operator=(const KmerGraph&) = delete;

    void build_from_reads(const Vec<DnaSeq>& reads, uint32_t min_cov) noexcept;

    /* Returns slot index in [0, cap_) or UINT32_MAX if not found / not active. */
    uint32_t find_active(uint64_t kmer) const noexcept;

    uint32_t capacity() const noexcept { return cap_; }
    KmerEntry* entries() noexcept { return table_; }
    const KmerEntry* entries() const noexcept { return table_; }
    const KmerGraphStats& stats() const noexcept { return stats_; }

    void reset_visited() noexcept;

private:
    void alloc_table(uint32_t new_cap) noexcept;
    void grow_table() noexcept;
    void insert_kmer(uint64_t kmer) noexcept;
    void compact_active_table(uint32_t min_cov) noexcept;
    void build_adjacency() noexcept;

    KmerEntry* table_ = nullptr;
    uint32_t cap_ = 0;
    uint32_t mask_ = 0;
    uint32_t occupied_ = 0;
    KmerGraphStats stats_;
};

} // namespace dbg

#endif // DEBRUIJN_KMER_GRAPH_HPP
