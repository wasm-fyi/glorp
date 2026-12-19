#ifndef DEBRUIJN_UNITIG_HPP
#define DEBRUIJN_UNITIG_HPP

#include <stdint.h>
#include "arena.hpp"
#include "dna.hpp"
#include "kmer_graph.hpp"

namespace dbg {

struct Unitig {
    uint32_t id = 0;
    DnaSeq seq;
    uint32_t kmer_count = 0;
    uint64_t total_cov = 0;
    uint32_t min_cov = 0;
    uint32_t max_cov = 0;
    Vec<uint32_t> out_edges;
    Vec<uint32_t> in_edges;
    bool alive = false;
    bool is_circular = false;

    uint32_t cov_x100() const noexcept {
        return kmer_count ? static_cast<uint32_t>((total_cov * 100ULL) / kmer_count) : 0u;
    }

    uint32_t added_bp() const noexcept {
        return seq.len >= K_MINUS_1 ? (seq.len - K_MINUS_1) : 0u;
    }
};

class UnitigGraph {
public:
    Vec<Unitig> unitigs;

    void build_from_kmer_graph(KmerGraph& kg) noexcept;

    uint32_t compact_linear_chains() noexcept;

    void add_edge(uint32_t u, uint32_t v) noexcept;
    void remove_edge(uint32_t u, uint32_t v) noexcept;
    void kill_unitig(uint32_t u) noexcept;

    uint32_t count_alive() const noexcept;
    uint32_t bulk_mean_cov_x100() const noexcept;
};

} // namespace dbg

#endif // DEBRUIJN_UNITIG_HPP
