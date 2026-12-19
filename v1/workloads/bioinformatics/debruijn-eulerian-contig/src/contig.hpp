#ifndef DEBRUIJN_CONTIG_HPP
#define DEBRUIJN_CONTIG_HPP

#include <stdint.h>
#include "arena.hpp"
#include "dna.hpp"
#include "unitig.hpp"

namespace dbg {

struct Contig {
    DnaSeq seq;
    uint32_t cov_x100 = 0;
    bool is_circular = false;
};

struct AssemblyMetrics {
    uint32_t num_contigs = 0;
    uint32_t total_bp = 0;
    uint32_t largest_contig = 0;
    uint32_t n50 = 0;
    uint32_t l50 = 0;
    uint32_t gc_permille = 0;
    uint32_t truth_kmers_total = 0;
    uint32_t truth_kmers_found = 0;
    uint32_t recall_permille = 0;
    uint64_t checksum = 0;
};

AssemblyMetrics extract_and_evaluate_contigs(
    const UnitigGraph& g,
    const DnaSeq& reference,
    bool circular) noexcept;

} // namespace dbg

#endif // DEBRUIJN_CONTIG_HPP
