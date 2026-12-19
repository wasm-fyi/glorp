module ungapped;

import core.simd;
import ldc.simd;
import types;
import kmer_index;

@nogc nothrow:

/// SIMD128 16-byte block comparison helper for fast ungapped extension scoring.
/// Returns the number of matching bases in a 16-byte lane comparison and updates score/best.
pragma(inline, true)
int simdMatchMask16(const(ubyte)* a, const(ubyte)* b) {
    ubyte16 va = loadUnaligned!ubyte16(a);
    ubyte16 vb = loadUnaligned!ubyte16(b);
    byte16 sb = equalMask!ubyte16(va, vb);
    // Reduce lane equality mask: each equal lane is -1 as signed byte
    int score = 0;
    // Sign-extended lane extraction counts exact matches
    foreach (lane; 0 .. 16) {
        int m = cast(int) sb[lane]; // -1 on match, 0 on mismatch -> sign-ext
        score += (m != 0) ? SCORE_MATCH : SCORE_MISMATCH;
    }
    return score;
}

/// Extends an ungapped alignment bidirectionally from hit (qHit, sHit) using X-drop pruning.
UngappedHSP extendUngappedXDrop(
    const(ubyte)* query, int qLen,
    const(ubyte)* subj, int sLen,
    int qHit, int sHit
) {
    // Score the initial 11-mer seed
    int seedScore = KMER_W * SCORE_MATCH;

    // Extend left
    int ql = qHit - 1;
    int sl = sHit - 1;
    int curScore = 0;
    int bestLeft = 0;
    int bestQL = qHit;
    int bestSL = sHit;

    while (ql >= 0 && sl >= 0) {
        if (ql >= 15 && sl >= 15) {
            int blkScore = simdMatchMask16(query + ql - 15, subj + sl - 15);
            if (curScore + blkScore >= bestLeft - X_DROP_UNGAPPED && blkScore > 0) {
                curScore += blkScore;
                ql -= 16;
                sl -= 16;
                if (curScore > bestLeft) {
                    bestLeft = curScore;
                    bestQL = ql + 1;
                    bestSL = sl + 1;
                }
                continue;
            }
        }
        int delta = (query[ql] == subj[sl]) ? SCORE_MATCH : SCORE_MISMATCH;
        curScore += delta;
        if (curScore > bestLeft) {
            bestLeft = curScore;
            bestQL = ql;
            bestSL = sl;
        }
        if (bestLeft - curScore > X_DROP_UNGAPPED) break;
        ql--;
        sl--;
    }

    // Extend right
    int qr = qHit + KMER_W;
    int sr = sHit + KMER_W;
    curScore = 0;
    int bestRight = 0;
    int bestQR = qHit + KMER_W;
    int bestSR = sHit + KMER_W;

    while (qr < qLen && sr < sLen) {
        if (qr + 16 <= qLen && sr + 16 <= sLen) {
            int blkScore = simdMatchMask16(query + qr, subj + sr);
            if (curScore + blkScore >= bestRight - X_DROP_UNGAPPED && blkScore > 0) {
                curScore += blkScore;
                qr += 16;
                sr += 16;
                if (curScore > bestRight) {
                    bestRight = curScore;
                    bestQR = qr;
                    bestSR = sr;
                }
                continue;
            }
        }
        int delta = (query[qr] == subj[sr]) ? SCORE_MATCH : SCORE_MISMATCH;
        curScore += delta;
        if (curScore > bestRight) {
            bestRight = curScore;
            bestQR = qr + 1;
            bestSR = sr + 1;
        }
        if (bestRight - curScore > X_DROP_UNGAPPED) break;
        qr++;
        sr++;
    }

    UngappedHSP hsp;
    hsp.qStart = bestQL;
    hsp.qEnd = bestQR;
    hsp.sStart = bestSL;
    hsp.sEnd = bestSR;
    hsp.qSeed = (bestQL + bestQR) >> 1;
    hsp.sSeed = (bestSL + bestSR) >> 1;
    hsp.score = seedScore + bestLeft + bestRight;
    return hsp;
}

/// Scans subject against indexed query using NCBI BLAST two-hit diagonal seeding.
int findTwoHitUngappedHSPs(
    ref const(KmerIndex11) idx,
    const(ubyte)* query, int qLen,
    const(ubyte)* subj, int sLen,
    int* lastHitS,
    int* lastExtendS,
    UngappedHSP* outHSPs,
    int maxOut
) {
    if (sLen < KMER_W || qLen < KMER_W) return 0;

    for (int d = 0; d < NUM_DIAGS; ++d) {
        lastHitS[d] = -100000;
        lastExtendS[d] = -100000;
    }

    int count = 0;
    uint rolling = 0;
    const uint mask22 = (1u << (2 * KMER_W)) - 1u;

    for (int i = 0; i < sLen; ++i) {
        rolling = ((rolling << 2) | (cast(uint) subj[i] & 3u)) & mask22;
        if (i + 1 < KMER_W) continue;

        int sPos = i + 1 - KMER_W;
        if (isLowComplexity11(rolling)) continue;

        uint b = hashKmer22(rolling);
        int qPos = idx.bucketHead[b];
        while (qPos >= 0) {
            if (idx.kmerCode[qPos] == rolling) {
                int diag = sPos - qPos + MAX_QUERY_LEN;
                if (diag >= 0 && diag < NUM_DIAGS) {
                    int prevS = lastHitS[diag];
                    int dist = sPos - prevS;
                    // Two-hit trigger: non-overlapping (dist >= KMER_W) and within TWO_HIT_WINDOW
                    if (dist >= KMER_W && dist <= TWO_HIT_WINDOW && sPos > lastExtendS[diag]) {
                        UngappedHSP hsp = extendUngappedXDrop(query, qLen, subj, sLen, qPos, sPos);
                        lastExtendS[diag] = hsp.sEnd;
                        if (hsp.score >= S_CUTOFF_UNGAPPED && count < maxOut) {
                            outHSPs[count++] = hsp;
                        }
                    }
                    lastHitS[diag] = sPos;
                }
            }
            qPos = idx.nextPos[qPos];
        }
    }
    return count;
}
