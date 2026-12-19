module main;

import types;
import kmer_index;
import ungapped;
import gapped_xdrop;
import karlin;
import synth_seq;

@nogc nothrow:

enum int NUM_QUERIES = 4;
enum int NUM_CONTIGS = 8;
enum int QUERY_LEN = 640;
enum int CONTIG_LEN = 6144;

__gshared ubyte[NUM_QUERIES][QUERY_LEN] g_queries = void;
__gshared ubyte[NUM_CONTIGS][CONTIG_LEN] g_contigs = void;
__gshared KmerIndex11 g_index = void;
__gshared int[NUM_DIAGS] g_lastHitS = void;
__gshared int[NUM_DIAGS] g_lastExtendS = void;
__gshared UngappedHSP[MAX_UNGAPPED_HSPS] g_ungapped = void;
__gshared GappedDPWorkspace g_dpWs = void;
__gshared GappedHSP[MAX_GAPPED_HSPS] g_gapped = void;

extern(C) ulong benchmark() {
    ulong rng = 0xB1A575EED0000001UL;

    // 1. Synthesize 4 query genes and 8 subject contigs (49,152 bp database)
    for (int q = 0; q < NUM_QUERIES; ++q) {
        generateRandomDNA(g_queries[q].ptr, QUERY_LEN, rng);
    }
    for (int c = 0; c < NUM_CONTIGS; ++c) {
        generateRandomDNA(g_contigs[c].ptr, CONTIG_LEN, rng);
        // Embed homologous domains with varying divergence and indels
        int qIdx = c % NUM_QUERIES;
        plantHomolog(g_queries[qIdx].ptr, 64, 220, g_contigs[c].ptr, 400 + c * 317, CONTIG_LEN, rng, 6, 47);
        int qIdx2 = (c + 1) % NUM_QUERIES;
        plantHomolog(g_queries[qIdx2].ptr, 280, 180, g_contigs[c].ptr, 3200 + c * 191, CONTIG_LEN, rng, 9, 31);
    }

    ulong hash = 14695981039346656037UL;
    const int totalDbLen = NUM_CONTIGS * CONTIG_LEN;

    // 2. Run two-hit BLAST pipeline for each query across all subject contigs
    for (int q = 0; q < NUM_QUERIES; ++q) {
        buildKmerIndex(g_index, g_queries[q].ptr, QUERY_LEN);

        int gappedCount = 0;
        for (int c = 0; c < NUM_CONTIGS; ++c) {
            int nUngapped = findTwoHitUngappedHSPs(
                g_index,
                g_queries[q].ptr, QUERY_LEN,
                g_contigs[c].ptr, CONTIG_LEN,
                g_lastHitS.ptr, g_lastExtendS.ptr,
                g_ungapped.ptr, MAX_UNGAPPED_HSPS
            );

            hash = fnv1a64(hash, cast(ulong) nUngapped);
            for (int u = 0; u < nUngapped && gappedCount < MAX_GAPPED_HSPS; ++u) {
                hash = fnv1a64(hash, cast(ulong) g_ungapped[u].score);
                GappedHSP gh = extendGappedFromSeed(
                    g_dpWs, c,
                    g_queries[q].ptr, QUERY_LEN,
                    g_contigs[c].ptr, CONTIG_LEN,
                    g_ungapped[u]
                );
                if (gh.rawScore >= S_CUTOFF_GAPPED) {
                    g_gapped[gappedCount++] = gh;
                }
            }
        }

        int kept = deduplicateAndRankHSPs(g_gapped.ptr, gappedCount, QUERY_LEN, totalDbLen);
        hash = fnv1a64(hash, cast(ulong) kept);
        for (int k = 0; k < kept; ++k) {
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].contigId);
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].rawScore);
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].qStart);
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].qEnd);
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].sStart);
            hash = fnv1a64(hash, cast(ulong) g_gapped[k].sEnd);
            long qBits = cast(long)(g_gapped[k].bitscore * 1000.0);
            hash = fnv1a64(hash, cast(ulong) qBits);
        }
    }

    return hash;
}
