#include "poa_graph.hpp"
#include "poa_simd_aligner.hpp"
#include "read_simulator.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

static inline uint64_t mix_u64(uint64_t acc, uint64_t v) {
    uint64_t pair[2] = {acc, v};
    return XXH64(pair, sizeof(pair), 0x504F4153494D4432ULL);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    PoaCorpus corpus = generate_poa_corpus(0x53504F4120260003ULL);

    PoaAlignParams params{};
    params.match = 5;
    params.mismatch = -4;
    params.gap_open = -8;
    params.gap_ext = -6;
    params.band_half = 56;

    uint64_t digest = 0x504F414441473132ULL;
    int32_t total_nodes = 0;
    int32_t total_edges = 0;
    int32_t total_edit_dist = 0;

    int32_t *align_buf = (int32_t *)glorp_malloc(512 * sizeof(int32_t));
    PoaAlignWorkspace ws{};
    ws.init();

    for (int32_t l = 0; l < corpus.n_loci; l++) {
        const LocusReadSet &locus = corpus.loci[l];
        PoaGraph graph{};
        graph.init(locus.truth_len * 3);

        // Seed POA DAG with first read
        graph.add_alignment(locus.reads[0].seq, locus.reads[0].len, nullptr, locus.reads[0].weight);

        // Iteratively align every remaining noisy read onto the topological DAG via SIMD128 banded DP
        for (int32_t r = 1; r < locus.n_reads; r++) {
            const NoisyRead &rd = locus.reads[r];
            PoaAlignResult ar = poa_align_simd128(graph, rd.seq, rd.len, params, ws, align_buf);
            graph.add_alignment(rd.seq, rd.len, align_buf, rd.weight);

            digest = mix_u64(digest, (uint64_t)(uint32_t)ar.score);
            digest = mix_u64(digest, ((uint64_t)(uint32_t)ar.aligned_bases << 32) |
                                     ((uint32_t)ar.insertions << 16) | (uint32_t)ar.deletions);
        }

        // Extract heaviest-bundle consensus and evaluate polishing accuracy vs ground truth
        PoaConsensus cons = graph.generate_consensus();
        int32_t ed = compute_edit_distance(cons.seq, cons.len, locus.truth, locus.truth_len);
        total_edit_dist += ed;

        // Project all reads onto topologically ordered MSA columns
        PoaMsaSummary msa = graph.summarize_msa();

        total_nodes += graph.n_nodes;
        total_edges += graph.n_edges;

        uint64_t cons_hash = cons.len > 0
            ? XXH64(cons.seq, (size_t)cons.len, (uint64_t)(l + 1))
            : 0ULL;
        uint64_t cov_hash = cons.len > 0
            ? XXH64(cons.coverage, (size_t)cons.len * sizeof(uint32_t), (uint64_t)(l + 101))
            : 0ULL;

        digest = mix_u64(digest, cons_hash);
        digest = mix_u64(digest, cov_hash);
        digest = mix_u64(digest, ((uint64_t)(uint32_t)cons.len << 32) | (uint32_t)cons.total_score);
        digest = mix_u64(digest, ((uint64_t)(uint32_t)ed << 32) | (uint32_t)msa.num_cols);
        digest = mix_u64(digest, ((uint64_t)msa.conserved_cols << 32) | msa.polymorphic_cols);
        digest = mix_u64(digest, msa.msa_hash);

        glorp_free(cons.seq);
        glorp_free(cons.coverage);
        graph.destroy();
    }

    // Sanity invariant: POA consensus across 6 noisy ~9% error loci (~1,275 bp) must polish to >98% accuracy
    if (total_edit_dist > 25) {
        __builtin_trap();
    }

    digest = mix_u64(digest, ((uint64_t)(uint32_t)total_nodes << 32) | (uint32_t)total_edges);
    digest = mix_u64(digest, (uint64_t)(uint32_t)total_edit_dist);

    ws.destroy();
    glorp_free(align_buf);
    return digest;
}
