#include <stdint.h>
#include "glorp_shim.h"
#include "dna.hpp"
#include "kmer_graph.hpp"
#include "unitig.hpp"
#include "simplify.hpp"
#include "contig.hpp"

namespace dbg {

struct DatasetReport {
    KmerGraphStats kstats;
    SimplifyStats sstats;
    AssemblyMetrics metrics;
    uint32_t initial_unitigs = 0;
    uint32_t final_unitigs = 0;
};

static DatasetReport assemble_dataset(const DatasetConfig& cfg) noexcept {
    DatasetReport rep;

    SimulatedDataset ds = simulate_dataset(cfg);

    KmerGraph kg;
    kg.build_from_reads(ds.reads, 2u);
    rep.kstats = kg.stats();

    /* Free read buffer early to keep peak arena footprint compact */
    ds.reads.free_mem();

    UnitigGraph ug;
    ug.build_from_kmer_graph(kg);
    rep.initial_unitigs = ug.count_alive();

    rep.sstats = simplify_graph(ug);
    rep.final_unitigs = ug.count_alive();

    rep.metrics = extract_and_evaluate_contigs(ug, ds.reference, ds.circular);
    return rep;
}

} // namespace dbg

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    /* Three biologically distinct synthetic sequencing datasets:
     * 1. Circular bacterial genome with SNPs, short indels, repeats, and sequencing noise
     * 2. Circular plasmid with interspersed/tandem repeats and abundant indel bubbles
     * 3. High-coverage polymorphic linear genomic region with dense heterozygous SNPs */
    static constexpr dbg::DatasetConfig DATASETS[3] = {
        {
            0x243F6A8885A308D3ULL, /* seed */
            15000u,                /* genome_len */
            true,                  /* circular */
            4u,                    /* num_repeats */
            60u,                   /* repeat_len */
            48u,                   /* num_snps */
            12u,                   /* num_indels */
            8u,                    /* num_gc_islands */
            100u,                  /* read_len */
            28u,                   /* coverage_depth */
            10000u,                /* err_rate_ppm (1.0%) */
            48u,                   /* num_hotspots */
            14u                    /* num_chimeras */
        },
        {
            0x13198A2E03707344ULL, /* seed */
            12000u,                /* genome_len */
            true,                  /* circular */
            6u,                    /* num_repeats */
            65u,                   /* repeat_len */
            38u,                   /* num_snps */
            24u,                   /* num_indels */
            6u,                    /* num_gc_islands */
            96u,                   /* read_len */
            30u,                   /* coverage_depth */
            11000u,                /* err_rate_ppm (1.1%) */
            44u,                   /* num_hotspots */
            16u                    /* num_chimeras */
        },
        {
            0xA4093822299F31D0ULL, /* seed */
            13500u,                /* genome_len */
            false,                 /* linear */
            5u,                    /* num_repeats */
            55u,                   /* repeat_len */
            56u,                   /* num_snps */
            16u,                   /* num_indels */
            8u,                    /* num_gc_islands */
            100u,                  /* read_len */
            28u,                   /* coverage_depth */
            9500u,                 /* err_rate_ppm (0.95%) */
            46u,                   /* num_hotspots */
            14u                    /* num_chimeras */
        }
    };

    uint64_t final_words[3 * 5];

    for (uint32_t d = 0; d < 3u; ++d) {
        glorp_heap_reset();
        dbg::DatasetReport rep = dbg::assemble_dataset(DATASETS[d]);

        /* Sanity invariants: real simplification work and >95% reference k-mer recall */
        if (rep.sstats.tips_pruned == 0u ||
            rep.sstats.bubbles_popped == 0u ||
            rep.metrics.recall_permille < 950u ||
            rep.metrics.num_contigs == 0u) {
            __builtin_trap();
        }

        uint32_t base = d * 5u;
        final_words[base + 0u] = rep.metrics.checksum;
        final_words[base + 1u] = (static_cast<uint64_t>(rep.sstats.tips_pruned) << 32) |
                                 static_cast<uint64_t>(rep.sstats.bubbles_popped);
        final_words[base + 2u] = (static_cast<uint64_t>(rep.sstats.crosslinks_pruned) << 32) |
                                 static_cast<uint64_t>(rep.sstats.unitigs_merged);
        final_words[base + 3u] = (static_cast<uint64_t>(rep.metrics.n50) << 32) |
                                 static_cast<uint64_t>(rep.metrics.recall_permille);
        final_words[base + 4u] = (static_cast<uint64_t>(rep.kstats.active_kmers) << 32) |
                                 static_cast<uint64_t>(rep.kstats.filtered_noise_kmers);
    }

    return dbg::hash_bytes_xxh3(final_words, sizeof(final_words));
}
