module genome_sim;

import types;

// Global Memory64 datasets (all explicitly initialized/reset inside benchmark())
__gshared ubyte[GENOME_LEN + 16] gGenome;
__gshared GeneModel[NUM_GENES] gGenes;
__gshared ubyte[NUM_READS * READ_LEN] gReads;
__gshared ubyte[NUM_READS] gReadTruthSpliced;

// Build a realistic 32,768 bp eukaryotic multi-gene genome with canonical GT-AG,
// semi-canonical GC-AG, and minor AT-AC splice junctions + 768 RNA-seq reads.
@nogc nothrow void buildGenomeAndReads(ulong seed) {
    ulong rng = seed;

    // 1. Fill background intergenic/intronic DNA with realistic GC ~44%
    for (size_t i = 0; i < GENOME_LEN; i++) {
        uint r = cast(uint)(splitMix64(rng) & 0xFFu);
        ubyte b;
        if (r < 72)       b = BASE_A;
        else if (r < 128) b = BASE_C;
        else if (r < 184) b = BASE_G;
        else              b = BASE_T;
        gGenome[i] = b;
    }
    // Sentinel terminator past GENOME_LEN
    for (size_t i = GENOME_LEN; i < GENOME_LEN + 16; i++) {
        gGenome[i] = BASE_N;
    }

    // 2. Implant 24 multi-exon genes evenly across the 32 KiB chromosome
    uint cursor = 240;
    for (size_t g = 0; g < NUM_GENES; g++) {
        GeneModel* gm = &gGenes[g];
        gm.strand = cast(ubyte)(g & 1);
        // 80% GT-AG, 12.5% GC-AG, 7.5% AT-AC
        if (g % 8 == 5)      gm.spliceType = 1; // GC-AG
        else if (g % 12 == 11) gm.spliceType = 2; // AT-AC
        else                 gm.spliceType = 0; // GT-AG

        uint nExons = 3 + cast(uint)(splitMix64(rng) % 3u); // 3..5 exons
        if (nExons > MAX_EXONS_GENE) nExons = MAX_EXONS_GENE;
        gm.numExons = nExons;

        for (uint e = 0; e < nExons; e++) {
            uint eLen = 85 + cast(uint)(splitMix64(rng) % 95u); // 85..179 bp exon
            if (cursor + eLen + 320 >= GENOME_LEN) {
                gm.numExons = e;
                break;
            }
            gm.exons[e].start = cursor;
            gm.exons[e].len   = eLen;

            // Slight GC elevation in coding exons (~52%)
            for (uint p = 0; p < eLen; p++) {
                uint r = cast(uint)(splitMix64(rng) & 0xFFu);
                ubyte b;
                if (r < 62)       b = BASE_A;
                else if (r < 128) b = BASE_C;
                else if (r < 194) b = BASE_G;
                else              b = BASE_T;
                gGenome[cursor + p] = b;
            }

            cursor += eLen;
            if (e + 1 < nExons) {
                uint iLen = 90 + cast(uint)(splitMix64(rng) % 210u); // 90..299 bp intron
                uint iStart = cursor;
                uint iEnd   = cursor + iLen;

                // Implant authentic consensus splice donor/acceptor & polypyrimidine tract!
                if (gm.strand == 0) {
                    // Forward-strand gene: GT-AG / GC-AG / AT-AC
                    if (gm.spliceType == 0) {
                        gGenome[iStart]     = BASE_G; gGenome[iStart + 1] = BASE_T;
                        gGenome[iEnd - 2]   = BASE_A; gGenome[iEnd - 1]   = BASE_G;
                    } else if (gm.spliceType == 1) {
                        gGenome[iStart]     = BASE_G; gGenome[iStart + 1] = BASE_C;
                        gGenome[iEnd - 2]   = BASE_A; gGenome[iEnd - 1]   = BASE_G;
                    } else {
                        gGenome[iStart]     = BASE_A; gGenome[iStart + 1] = BASE_T;
                        gGenome[iEnd - 2]   = BASE_A; gGenome[iEnd - 1]   = BASE_C;
                    }
                    // Polypyrimidine tract (C/T rich) upstream of 3' acceptor
                    for (uint pp = 4; pp <= 12 && iEnd > pp; pp++) {
                        if ((splitMix64(rng) & 3u) != 0) {
                            gGenome[iEnd - pp] = ((splitMix64(rng) & 1u) != 0) ? BASE_T : BASE_C;
                        }
                    }
                } else {
                    // Reverse-strand gene: CT-AC / CT-GC / GT-AT
                    if (gm.spliceType == 0) {
                        gGenome[iStart]     = BASE_C; gGenome[iStart + 1] = BASE_T;
                        gGenome[iEnd - 2]   = BASE_A; gGenome[iEnd - 1]   = BASE_C;
                    } else if (gm.spliceType == 1) {
                        gGenome[iStart]     = BASE_C; gGenome[iStart + 1] = BASE_T;
                        gGenome[iEnd - 2]   = BASE_G; gGenome[iEnd - 1]   = BASE_C;
                    } else {
                        gGenome[iStart]     = BASE_G; gGenome[iStart + 1] = BASE_T;
                        gGenome[iEnd - 2]   = BASE_A; gGenome[iEnd - 1]   = BASE_T;
                    }
                }
                cursor = iEnd;
            }
        }
        // Intergenic spacer
        cursor += 120 + cast(uint)(splitMix64(rng) % 140u);
    }

    // 3. Simulate 768 RNA-seq reads (100 bp) from spliced mRNA transcripts
    //    Includes constitutive isoforms, exon-skipping isoforms, short-overhang
    //    splice reads, multi-junction reads, SNPs, micro-indels, and 3' soft-clips!
    ubyte[1024] txBuf;
    ubyte[1024] txJuncFlag;

    for (size_t rIdx = 0; rIdx < NUM_READS; rIdx++) {
        size_t gIdx = rIdx % NUM_GENES;
        const(GeneModel)* gm = &gGenes[gIdx];
        if (gm.numExons < 2) {
            gIdx = 0;
            gm = &gGenes[gIdx];
        }

        // Choose isoform: 75% constitutive, 25% exon-skipping (skip middle exon if >=3 exons)
        int skipExon = -1;
        if (gm.numExons >= 3 && (splitMix64(rng) & 3u) == 0u) {
            skipExon = 1 + cast(int)(splitMix64(rng) % (gm.numExons - 2));
        }

        // Assemble spliced mRNA transcript in txBuf
        size_t txLen = 0;
        for (uint e = 0; e < gm.numExons; e++) {
            if (cast(int)e == skipExon) continue;
            uint s = gm.exons[e].start;
            uint l = gm.exons[e].len;
            if (txLen + l > 1000) break;
            for (uint p = 0; p < l; p++) {
                txBuf[txLen] = gGenome[s + p];
                txJuncFlag[txLen] = (p == 0 && txLen > 0) ? 1 : 0;
                txLen++;
            }
        }

        // Choose read start position: bias 65% of reads to cross at least one splice junction!
        size_t startPos = 0;
        if (txLen > READ_LEN) {
            bool wantSpliced = (splitMix64(rng) % 100u) < 65u;
            if (wantSpliced) {
                // Pick a junction position inside transcript
                size_t[MAX_EXONS_GENE] jPos;
                size_t jCnt = 0;
                for (size_t k = 12; k + 12 < txLen; k++) {
                    if (txJuncFlag[k] != 0 && jCnt < MAX_EXONS_GENE) {
                        jPos[jCnt++] = k;
                    }
                }
                if (jCnt > 0) {
                    size_t chosenJ = jPos[splitMix64(rng) % jCnt];
                    // Overhang between 12 and 86 bp (exercises both balanced and short-overhang splice reads!)
                    size_t leftOv = 12 + cast(size_t)(splitMix64(rng) % 75u);
                    if (chosenJ > leftOv) startPos = chosenJ - leftOv;
                    if (startPos + READ_LEN > txLen) startPos = txLen - READ_LEN;
                } else {
                    startPos = cast(size_t)(splitMix64(rng) % (txLen - READ_LEN));
                }
            } else {
                startPos = cast(size_t)(splitMix64(rng) % (txLen - READ_LEN));
            }
        }

        ubyte* dst = &gReads[rIdx * READ_LEN];
        ubyte crossedJunc = 0;
        for (size_t p = 0; p < READ_LEN; p++) {
            size_t tp = startPos + p;
            if (tp < txLen) {
                dst[p] = txBuf[tp];
                if (p > 0 && txJuncFlag[tp] != 0) crossedJunc = 1;
            } else {
                dst[p] = BASE_A; // 3' poly-A tail
            }
        }
        gReadTruthSpliced[rIdx] = crossedJunc;

        // Inject realistic sequencing errors: ~0.9% substitution SNPs
        for (size_t p = 0; p < READ_LEN; p++) {
            if ((splitMix64(rng) & 0x7Fu) == 0u) {
                dst[p] = cast(ubyte)((dst[p] + 1 + (splitMix64(rng) % 3u)) & 3u);
            }
        }

        // Occasional 1-bp deletion or insertion in ~8% of unspliced/middle bases
        if ((splitMix64(rng) % 13u) == 0u) {
            size_t mutPos = 35 + cast(size_t)(splitMix64(rng) % 30u);
            if ((splitMix64(rng) & 1u) == 0u) {
                // 1-bp deletion in read (shift left)
                for (size_t p = mutPos; p + 1 < READ_LEN; p++) dst[p] = dst[p + 1];
                dst[READ_LEN - 1] = cast(ubyte)(splitMix64(rng) & 3u);
            } else {
                // 1-bp insertion in read (shift right)
                for (size_t p = READ_LEN - 1; p > mutPos; p--) dst[p] = dst[p - 1];
                dst[mutPos] = cast(ubyte)(splitMix64(rng) & 3u);
            }
        }

        // Occasional 6-bp 3' adapter soft-clipping tail (~10% of reads)
        if ((splitMix64(rng) % 10u) == 0u) {
            static immutable ubyte[6] ADAPTER = [BASE_A, BASE_G, BASE_A, BASE_T, BASE_C, BASE_G];
            for (size_t p = 0; p < 6; p++) {
                dst[READ_LEN - 6 + p] = ADAPTER[p];
            }
        }

        // Reverse-complement ~50% of reads (unstranded RNA-seq library!)
        if ((gm.strand == 1) || ((splitMix64(rng) & 1u) != 0u)) {
            for (size_t p = 0; p < READ_LEN / 2; p++) {
                ubyte a = compBase(dst[p]);
                ubyte b = compBase(dst[READ_LEN - 1 - p]);
                dst[p] = b;
                dst[READ_LEN - 1 - p] = a;
            }
        }
    }
}
