module main;

import types;
import genome_sim;
import suffix_array;
import splice_dp;

__gshared ReadAlignment[NUM_READS] gAlignments;

@nogc nothrow private AlignmentStats runAlignmentPass(bool twoPassMode) {
    AlignmentStats st;
    memset(&st, 0, st.sizeof);

    for (size_t r = 0; r < NUM_READS; r++) {
        ReadAlignment aln = alignReadSTAR(&gReads[r * READ_LEN], twoPassMode);
        gAlignments[r] = aln;

        if (aln.mapped == 0) {
            st.unmapped++;
            continue;
        }
        if (aln.mapped == 1) st.uniqueMapped++;
        else                 st.multiMapped++;

        st.totalAlignScore += aln.score;

        if (aln.numJunctions > 0) {
            st.splicedReads++;
            if (aln.numJunctions >= 2) st.multiJunctionReads++;

            bool isUniq = (aln.mapped == 1);
            ushort ov = cast(ushort)(aln.numMappedBases / (aln.numJunctions + 1));
            for (ubyte j = 0; j < aln.numJunctions; j++) {
                ubyte m = aln.sjMotif[j];
                if (m == MOTIF_GT_AG || m == MOTIF_CT_AC)      st.canonicalGtAgHits++;
                else if (m == MOTIF_GC_AG || m == MOTIF_CT_GC) st.semiCanonGcAgHits++;
                else if (m == MOTIF_AT_AC || m == MOTIF_GT_AT) st.minorAtAcHits++;
                recordSj(aln.sjStart[j], aln.sjEnd[j], m, isUniq, ov);
            }
        }
    }

    // Audit discovered splice junctions against ground-truth eukaryotic gene introns
    uint truthHits = 0;
    for (size_t g = 0; g < NUM_GENES; g++) {
        const GeneModel* gm = &gGenes[g];
        for (uint e = 0; e + 1 < gm.numExons; e++) {
            uint iStart = gm.exons[e].start + gm.exons[e].len;
            uint iEnd   = gm.exons[e + 1].start;
            SpliceJunction* found = lookupSj(iStart, iEnd);
            if (found !is null && (found.uniqueCount + found.multiCount) > 0) {
                truthHits++;
            }
        }
    }
    st.novelSjCount = gSjUsed;
    st.truthSjRecovered = truthHits;
    return st;
}

extern(C) @nogc nothrow ulong benchmark() {
    // 1. Synthesize deterministic 32 KiB multi-gene eukaryotic genome + 768 RNA-seq reads
    buildGenomeAndReads(0x53544152524E4133UL);

    // 2. Build Memory64 Suffix Array + 8-mer STAR SAindex lookup table
    ulong saDigest = buildSuffixArrayAndIndex();

    // 3. STAR Pass-1: MMP search + donor/acceptor Splice DP + novel SJ discovery
    resetSjTable();
    AlignmentStats pass1 = runAlignmentPass(false);

    // 4. Promote high-confidence Pass-1 splice junctions into Pass-2 SJ database
    uint promoted = promotePass1Junctions();

    // 5. STAR Pass-2 (--twopassMode Basic): Re-align reads with annotated SJ bonuses
    AlignmentStats pass2 = runAlignmentPass(true);

    // 6. Compute exact XXH64 checksum across Memory64 SA, alignments, SJ table, and stats
    ulong h = saDigest;
    h = XXH64(&gAlignments[0], gAlignments.sizeof, h);
    h = XXH64(&gSjTable[0], gSjTable.sizeof, h);
    h = XXH64(&pass1, pass1.sizeof, h);
    h = XXH64(&pass2, pass2.sizeof, h);
    h ^= (cast(ulong)promoted * 0x9e3779b97f4a7c15UL);
    h *= 1099511628211UL;
    return h;
}
