module splice_dp;

import types;
import genome_sim;
import mmp_search;

// Global Pass-1 / Pass-2 Splice Junction Database (open-addressed hash table)
__gshared SpliceJunction[MAX_SJ_TABLE] gSjTable;
__gshared uint gSjUsed;

@nogc nothrow void resetSjTable() {
    memset(&gSjTable[0], 0, gSjTable.sizeof);
    gSjUsed = 0;
}

@nogc nothrow size_t sjHash(uint iStart, uint iEnd) {
    ulong key = (cast(ulong)iStart << 32) | cast(ulong)iEnd;
    key ^= key >> 33;
    key *= 0xff51afd7ed558ccdUL;
    key ^= key >> 33;
    return cast(size_t)(key & (MAX_SJ_TABLE - 1));
}

@nogc nothrow SpliceJunction* lookupSj(uint iStart, uint iEnd) {
    size_t idx = sjHash(iStart, iEnd);
    for (size_t probe = 0; probe < MAX_SJ_TABLE; probe++) {
        SpliceJunction* e = &gSjTable[idx];
        if (e.intronEnd == 0) return null;
        if (e.intronStart == iStart && e.intronEnd == iEnd) return e;
        idx = (idx + 1) & (MAX_SJ_TABLE - 1);
    }
    return null;
}

@nogc nothrow void recordSj(uint iStart, uint iEnd, ubyte motif, bool isUnique, ushort overhang) {
    size_t idx = sjHash(iStart, iEnd);
    for (size_t probe = 0; probe < MAX_SJ_TABLE; probe++) {
        SpliceJunction* e = &gSjTable[idx];
        if (e.intronEnd == 0) {
            e.intronStart = iStart;
            e.intronEnd   = iEnd;
            e.motif       = motif;
            e.annotated   = 0;
            e.uniqueCount = isUnique ? 1 : 0;
            e.multiCount  = isUnique ? 0 : 1;
            e.maxOverhang = overhang;
            gSjUsed++;
            return;
        }
        if (e.intronStart == iStart && e.intronEnd == iEnd) {
            if (isUnique) e.uniqueCount++;
            else          e.multiCount++;
            if (overhang > e.maxOverhang) e.maxOverhang = overhang;
            return;
        }
        idx = (idx + 1) & (MAX_SJ_TABLE - 1);
    }
}

// Promote high-confidence Pass-1 splice junctions for STAR 2-pass re-alignment
@nogc nothrow uint promotePass1Junctions() {
    uint promoted = 0;
    for (size_t i = 0; i < MAX_SJ_TABLE; i++) {
        SpliceJunction* e = &gSjTable[i];
        if (e.intronEnd == 0) continue;
        bool isCanon = (e.motif == MOTIF_GT_AG || e.motif == MOTIF_CT_AC);
        if ((isCanon && e.uniqueCount >= 1) || (e.uniqueCount >= 2 && e.maxOverhang >= 10)) {
            e.annotated = 1;
            promoted++;
        }
        // Reset pass-2 counts while retaining annotation flag
        e.uniqueCount = 0;
        e.multiCount  = 0;
        e.maxOverhang = 0;
    }
    return promoted;
}

// Evaluate gap/splice transition score from seed A to seed B on same strand & window.
// Returns true if valid transition, filling transScore, isSplice, bestIntronStart, bestIntronEnd, motif.
struct TransitionResult {
    bool  valid;
    bool  isSplice;
    int   score;
    int   mismatches;
    uint  intronStart;
    uint  intronEnd;
    ubyte motif;
    ubyte indelOp;   // 0=none, 2=I, 3=D
    ushort indelLen;
}

@nogc nothrow TransitionResult evaluateTransition(
    const ubyte* seq,
    const Seed* a,
    const Seed* b,
    bool twoPassMode) {

    TransitionResult res;
    res.valid = false;

    int aReadEnd = cast(int)a.readPos + cast(int)a.matchLen;
    int aGenEnd  = cast(int)a.genomePos + cast(int)a.matchLen;
    int bReadStart = cast(int)b.readPos;
    int bGenStart  = cast(int)b.genomePos;

    // Must progress in both read and genome coordinates
    if (bReadStart <= cast(int)a.readPos || bGenStart <= cast(int)a.genomePos) {
        return res;
    }
    if (bReadStart + cast(int)b.matchLen <= aReadEnd) {
        return res;
    }

    int dRead = bReadStart - aReadEnd;
    int dGen  = bGenStart  - aGenEnd;
    int diagDiff = dGen - dRead; // 0 => gapless, >0 => deletion/intron, <0 => insertion

    // Case 1: Gapless collinear stitch (same diagonal, separated by 1+ SNPs or overlapping)
    if (diagDiff == 0) {
        int score = 0;
        int mis = 0;
        if (dRead > 0) {
            // Score intervening mismatch region
            for (int k = 0; k < dRead; k++) {
                uint gp = cast(uint)(aGenEnd + k);
                if (gp >= GENOME_LEN) return res;
                if (seq[aReadEnd + k] == gGenome[gp]) {
                    score += 1;
                } else {
                    score -= 2;
                    mis++;
                }
            }
            // Add full score of seed B
            score += cast(int)b.matchLen;
        } else {
            // Overlapping seeds on same diagonal: add only non-overlapping suffix of B
            int newBases = (bReadStart + cast(int)b.matchLen) - aReadEnd;
            score += newBases;
        }
        res.valid = true;
        res.isSplice = false;
        res.score = score;
        res.mismatches = mis;
        return res;
    }

    // Case 2: Micro-indel (1..6 bp insertion or deletion) with local affine gap penalty
    if (diagDiff >= -6 && diagDiff <= 6) {
        int gapLen = (diagDiff > 0) ? diagDiff : -diagDiff;
        int gapPen = 4 + 2 * gapLen;
        int overlap = (dRead < 0) ? -dRead : 0;
        int addedBases = cast(int)b.matchLen - overlap;
        if (addedBases <= 0) return res;

        int mis = 0;
        int gapScore = 0;
        if (dRead > 0) {
            int span = dRead;
            if (diagDiff < 0) span = dGen > 0 ? dGen : 0;
            for (int k = 0; k < span; k++) {
                uint gp = cast(uint)(aGenEnd + k);
                if (gp >= GENOME_LEN) return res;
                if (seq[aReadEnd + k] == gGenome[gp]) gapScore += 1;
                else { gapScore -= 2; mis++; }
            }
        }
        res.valid = true;
        res.isSplice = false;
        res.score = addedBases + gapScore - gapPen;
        res.mismatches = mis;
        res.indelOp = (diagDiff > 0) ? 3 : 2; // 3=D, 2=I
        res.indelLen = cast(ushort)gapLen;
        return res;
    }

    // Case 3: STAR Spliced Intron Junction (MIN_INTRON_LEN <= intronLen <= MAX_INTRON_LEN)
    if (diagDiff >= MIN_INTRON_LEN && diagDiff <= MAX_INTRON_LEN) {
        // Search exact splice breakpoint rCut in [cutLo .. cutHi]
        // Left exon covers read [.. rCut), genome [.. aGenEnd + (rCut - aReadEnd))
        // Right exon covers read [rCut ..), genome [bGenStart - (bReadStart - rCut) ..)
        int cutLo = (dRead < 0) ? bReadStart : aReadEnd;
        int cutHi = (dRead < 0) ? aReadEnd   : bReadStart;
        // Expand scan window +/- 4 bp around seed boundaries to catch exact canonical GT-AG!
        int scanLo = cutLo - 4;
        int scanHi = cutHi + 4;
        if (scanLo < cast(int)a.readPos + 6) scanLo = cast(int)a.readPos + 6;
        if (scanHi > bReadStart + cast(int)b.matchLen - 6) scanHi = bReadStart + cast(int)b.matchLen - 6;
        if (scanLo > scanHi) return res;

        int bestScore = -1_000_000;
        int bestMis = 0;
        uint bestIStart = 0;
        uint bestIEnd   = 0;
        ubyte bestMotif = MOTIF_NONCANON;

        // Intron length log-like penalty (STAR: -log2(intronLen/64))
        int intronPen = 0;
        if (diagDiff > 512) intronPen = 2;
        else if (diagDiff > 256) intronPen = 1;

        for (int rCut = scanLo; rCut <= scanHi; rCut++) {
            int leftDelta  = rCut - aReadEnd;
            int rightDelta = bReadStart - rCut;
            int iStartSigned = aGenEnd + leftDelta;
            int iEndSigned   = bGenStart - rightDelta;

            if (iStartSigned < 0 || iEndSigned <= iStartSigned + MIN_INTRON_LEN) continue;
            if (cast(uint)iEndSigned >= GENOME_LEN) continue;

            uint iStart = cast(uint)iStartSigned;
            uint iEnd   = cast(uint)iEndSigned;

            // Evaluate exact bases between cutLo and cutHi around breakpoint
            int spanScore = 0;
            int spanMis   = 0;
            for (int r = scanLo; r < rCut; r++) {
                int gp = cast(int)a.genomePos + (r - cast(int)a.readPos);
                if (gp < 0 || cast(uint)gp >= GENOME_LEN) { spanScore -= 4; continue; }
                if (seq[r] == gGenome[gp]) spanScore += 1;
                else { spanScore -= 2; spanMis++; }
            }
            for (int r = rCut; r < scanHi; r++) {
                int gp = bGenStart - (bReadStart - r);
                if (gp < 0 || cast(uint)gp >= GENOME_LEN) { spanScore -= 4; continue; }
                if (seq[r] == gGenome[gp]) spanScore += 1;
                else { spanScore -= 2; spanMis++; }
            }

            ubyte motif = classifySpliceMotif(&gGenome[0], iStart, iEnd);
            // Sign-extend unpacked signed-byte motif score (exercises sign-ext!)
            int motifBonus = motifScoreSigned(motif);

            // Pass-2 annotated junction bonus (STAR --twopassMode Basic)
            int sjBonus = 0;
            if (twoPassMode) {
                SpliceJunction* known = lookupSj(iStart, iEnd);
                if (known !is null && known.annotated != 0) {
                    sjBonus = 6;
                }
            }

            int candScore = spanScore + motifBonus + sjBonus - intronPen;
            if (candScore > bestScore) {
                bestScore  = candScore;
                bestMis    = spanMis;
                bestIStart = iStart;
                bestIEnd   = iEnd;
                bestMotif  = motif;
            }
        }

        if (bestScore > -500_000) {
            int added = (bReadStart + cast(int)b.matchLen) - aReadEnd;
            // Subtract span length already scored inside scan window
            int netScore = added - (scanHi - scanLo) + bestScore;
            res.valid       = true;
            res.isSplice    = true;
            res.score       = netScore;
            res.mismatches  = bestMis;
            res.intronStart = bestIStart;
            res.intronEnd   = bestIEnd;
            res.motif       = bestMotif;
            return res;
        }
    }

    return res;
}

// Local ungapped extension on 5' (dir=-1) or 3' (dir=+1) flanks of a seed chain,
// automatically deciding between full end-to-end extension vs soft-clipping (adapter tail).
@nogc nothrow int extendFlank(
    const ubyte* seq,
    int rStart,
    int gStart,
    int dir,
    int maxSteps,
    out int outExtLen,
    out int outMis) {

    int bestScore = 0;
    int bestLen = 0;
    int bestMis = 0;
    int curScore = 0;
    int curMis = 0;

    for (int step = 1; step <= maxSteps; step++) {
        int r = rStart + dir * step;
        int g = gStart + dir * step;
        if (r < 0 || r >= cast(int)READ_LEN || g < 0 || g >= cast(int)GENOME_LEN) break;
        if (seq[r] == gGenome[g]) {
            curScore += 1;
        } else {
            curScore -= 2;
            curMis++;
        }
        if (curScore >= bestScore) {
            bestScore = curScore;
            bestLen   = step;
            bestMis   = curMis;
        }
        // X-drop termination for adapter / poly-A soft-clipping
        if (bestScore - curScore > 8) break;
    }

    outExtLen = bestLen;
    outMis    = bestMis;
    return bestScore;
}

// Align one RNA-seq read via STAR MMP seed clustering + transcript-level Splice DP
@nogc nothrow ReadAlignment alignReadSTAR(const ubyte* fwdRead, bool twoPassMode) {
    ReadAlignment bestAln;
    memset(&bestAln, 0, bestAln.sizeof);
    bestAln.score = -1_000_000;

    ubyte[READ_LEN] rcRead;
    Seed[MAX_SEEDS_READ] seeds;
    size_t nSeeds = findReadMMPs(fwdRead, &rcRead[0], &seeds[0]);
    if (nSeeds == 0) return bestAln;

    // Insertion-sort seeds by (strand, windowBin, readPos, genomePos)
    for (size_t i = 1; i < nSeeds; i++) {
        Seed key = seeds[i];
        uint keyBin = key.genomePos >> WINDOW_BIN_SHIFT;
        size_t j = i;
        while (j > 0) {
            const Seed* prev = &seeds[j - 1];
            uint prevBin = prev.genomePos >> WINDOW_BIN_SHIFT;
            bool greater = false;
            if (prev.strand != key.strand)           greater = prev.strand > key.strand;
            else if (prevBin != keyBin)              greater = prevBin > keyBin;
            else if (prev.readPos != key.readPos)    greater = prev.readPos > key.readPos;
            else                                     greater = prev.genomePos > key.genomePos;
            if (!greater) break;
            seeds[j] = seeds[j - 1];
            j--;
        }
        seeds[j] = key;
    }

    // Group contiguous seeds into genomic windows (merging adjacent bins within MAX_INTRON_LEN)
    int bestScore = -1_000_000;
    int secondBestScore = -1_000_000;

    size_t wStart = 0;
    while (wStart < nSeeds) {
        ubyte strand = seeds[wStart].strand;
        uint minGen = seeds[wStart].genomePos;
        uint maxGen = minGen;
        size_t wEnd = wStart + 1;
        while (wEnd < nSeeds && seeds[wEnd].strand == strand) {
            uint gp = seeds[wEnd].genomePos;
            if (gp > maxGen + MAX_INTRON_LEN + 256) break;
            if (gp > maxGen) maxGen = gp;
            wEnd++;
        }

        size_t wCount = wEnd - wStart;
        if (wCount > 48) wCount = 48; // Cap per-window DP complexity

        const ubyte* seq = (strand == 0) ? fwdRead : &rcRead[0];

        // --- STAR Seed-Chaining & Splice-Junction DP within this genomic window ---
        int[48] dpScore;
        int[48] dpPrev;
        TransitionResult[48] dpTrans;
        int[48] dpLeftExt;
        int[48] dpLeftMis;

        int winBestEnd = -1;
        int winBestScore = -1_000_000;
        int winBestRightExt = 0;
        int winBestRightMis = 0;

        for (size_t i = 0; i < wCount; i++) {
            const Seed* si = &seeds[wStart + i];
            int lExt = 0, lMis = 0;
            int lScore = 0;
            if (si.readPos > 0) {
                lScore = extendFlank(seq, cast(int)si.readPos, cast(int)si.genomePos, -1, cast(int)si.readPos, lExt, lMis);
            }
            dpLeftExt[i] = lExt;
            dpLeftMis[i] = lMis;
            // Base DP score starting chain at seed i (includes sign-extended bias)
            dpScore[i] = cast(int)si.matchLen + lScore + (cast(int)si.scoreBias >> 3);
            dpPrev[i]  = -1;
            dpTrans[i].valid = false;

            for (size_t j = 0; j < i; j++) {
                TransitionResult tr = evaluateTransition(seq, &seeds[wStart + j], si, twoPassMode);
                if (!tr.valid) continue;
                int cand = dpScore[j] + tr.score;
                if (cand > dpScore[i]) {
                    dpScore[i] = cand;
                    dpPrev[i]  = cast(int)j;
                    dpTrans[i] = tr;
                }
            }

            // Evaluate 3' flank extension from seed i
            int rEnd = cast(int)si.readPos + cast(int)si.matchLen;
            int gEnd = cast(int)si.genomePos + cast(int)si.matchLen;
            int rExt = 0, rMis = 0;
            int rScore = 0;
            if (rEnd < cast(int)READ_LEN) {
                rScore = extendFlank(seq, rEnd - 1, gEnd - 1, +1, cast(int)READ_LEN - rEnd, rExt, rMis);
            }
            int totalScore = dpScore[i] + rScore;
            if (totalScore > winBestScore) {
                winBestScore    = totalScore;
                winBestEnd      = cast(int)i;
                winBestRightExt = rExt;
                winBestRightMis = rMis;
            }
        }

        // Track top-2 alignment scores across windows to detect unique vs multi-mappers
        if (winBestScore >= 42 && winBestEnd >= 0) {
            if (winBestScore > bestScore) {
                secondBestScore = bestScore;
                bestScore = winBestScore;

                // Reconstruct alignment chain, splice junctions, and compact CIGAR
                int[16] chainIdx;
                int chainLen = 0;
                int cur = winBestEnd;
                while (cur >= 0 && chainLen < 16) {
                    chainIdx[chainLen++] = cur;
                    cur = dpPrev[cur];
                }

                ReadAlignment aln;
                memset(&aln, 0, aln.sizeof);
                aln.score  = winBestScore;
                aln.strand = strand;
                aln.mapped = 1;

                int firstIdx = chainIdx[chainLen - 1];
                int lastIdx  = chainIdx[0];
                const Seed* sFirst = &seeds[wStart + firstIdx];
                const Seed* sLast  = &seeds[wStart + lastIdx];

                uint gStart = (sFirst.genomePos >= cast(uint)dpLeftExt[firstIdx])
                    ? (sFirst.genomePos - cast(uint)dpLeftExt[firstIdx]) : 0;
                uint gEnd = sLast.genomePos + sLast.matchLen + cast(uint)winBestRightExt;
                aln.genomeStart = gStart;
                aln.genomeEnd   = gEnd;

                int mappedBases = dpLeftExt[firstIdx] + cast(int)sFirst.matchLen + winBestRightExt;
                int totalMis = dpLeftMis[firstIdx] + winBestRightMis;

                // Emit 5' soft-clip CIGAR if unaligned prefix remains
                int leftClip = cast(int)sFirst.readPos - dpLeftExt[firstIdx];
                if (leftClip > 0 && aln.cigarLen < 16) {
                    aln.cigar[aln.cigarLen++] = cast(ushort)((leftClip << 4) | 4); // S
                }
                int curExonLen = dpLeftExt[firstIdx] + cast(int)sFirst.matchLen;

                // Walk chain forward from firstIdx -> lastIdx
                for (int c = chainLen - 2; c >= 0; c--) {
                    int idx = chainIdx[c];
                    const TransitionResult* tr = &dpTrans[idx];
                    const Seed* sPrev = &seeds[wStart + chainIdx[c + 1]];
                    const Seed* sCur  = &seeds[wStart + idx];
                    totalMis += tr.mismatches;
                    int addedR = (cast(int)sCur.readPos + cast(int)sCur.matchLen)
                               - (cast(int)sPrev.readPos + cast(int)sPrev.matchLen);
                    if (addedR > 0) mappedBases += addedR;

                    if (tr.isSplice) {
                        if (aln.cigarLen < 14) {
                            aln.cigar[aln.cigarLen++] = cast(ushort)((curExonLen << 4) | 0); // M
                            uint iLen = tr.intronEnd - tr.intronStart;
                            aln.cigar[aln.cigarLen++] = cast(ushort)(((iLen & 0xFFFu) << 4) | 1); // N
                        }
                        if (aln.numJunctions < 4) {
                            aln.sjStart[aln.numJunctions] = tr.intronStart;
                            aln.sjEnd[aln.numJunctions]   = tr.intronEnd;
                            aln.sjMotif[aln.numJunctions] = tr.motif;
                            aln.numJunctions++;
                        }
                        curExonLen = (addedR > 0) ? addedR : 1;
                    } else if (tr.indelOp != 0) {
                        if (aln.cigarLen < 14) {
                            aln.cigar[aln.cigarLen++] = cast(ushort)((curExonLen << 4) | 0); // M
                            aln.cigar[aln.cigarLen++] = cast(ushort)((tr.indelLen << 4) | tr.indelOp);
                        }
                        curExonLen = (addedR > 0) ? addedR : 1;
                    } else {
                        if (addedR > 0) curExonLen += addedR;
                    }
                }
                curExonLen += winBestRightExt;
                if (curExonLen > 0 && aln.cigarLen < 16) {
                    aln.cigar[aln.cigarLen++] = cast(ushort)((curExonLen << 4) | 0); // M
                }
                int rightClip = cast(int)READ_LEN - (cast(int)sLast.readPos + cast(int)sLast.matchLen + winBestRightExt);
                if (rightClip > 0 && aln.cigarLen < 16) {
                    aln.cigar[aln.cigarLen++] = cast(ushort)((rightClip << 4) | 4); // S
                }

                aln.numMappedBases = cast(ushort)mappedBases;
                aln.numMismatches  = cast(ushort)totalMis;
                bestAln = aln;
            } else if (winBestScore > secondBestScore) {
                secondBestScore = winBestScore;
            }
        }

        wStart = wEnd;
    }

    if (bestAln.mapped != 0 && secondBestScore >= bestScore - 2) {
        bestAln.mapped = 2; // Multi-mapper
    }

    return bestAln;
}
