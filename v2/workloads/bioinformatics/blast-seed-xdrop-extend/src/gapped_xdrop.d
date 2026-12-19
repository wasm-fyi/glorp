module gapped_xdrop;

import types;

@nogc nothrow:

enum int NEG_INF = -100000000;

struct GappedHalfResult {
    int score;
    int qExt;
    int sExt;
    int matches;
    int mismatches;
    int gaps;
}

/// Workspace for banded row-wise affine-gap X-drop dynamic programming.
struct GappedDPWorkspace {
    int[MAX_SUBJECT_LEN + 2] M;
    int[MAX_SUBJECT_LEN + 2] I;
    int[MAX_SUBJECT_LEN + 2] bestQ;
    int[MAX_SUBJECT_LEN + 2] bestS;
}

/// Half-extension affine-gap Smith-Waterman with X-drop band pruning.
/// If `reverse` is true, walks backwards from `(qOrigin - 1, sOrigin - 1)`.
GappedHalfResult extendGappedHalf(
    ref GappedDPWorkspace ws,
    const(ubyte)* query, int qLen,
    const(ubyte)* subj, int sLen,
    int qOrigin, int sOrigin,
    bool reverse
) {
    GappedHalfResult res;
    res.score = 0;
    res.qExt = 0;
    res.sExt = 0;

    int qAvail = reverse ? qOrigin : (qLen - qOrigin);
    int sAvail = reverse ? sOrigin : (sLen - sOrigin);
    if (qAvail <= 0 || sAvail <= 0) return res;

    // Band width dynamically shrinks from [lo .. hi] via X-drop
    int lo = 0;
    int hi = 0;

    ws.M[0] = 0;
    ws.I[0] = NEG_INF;
    int j = 1;
    while (j <= sAvail) {
        int val = -GAP_OPEN - GAP_EXTEND * j;
        if (val < -X_DROP_GAPPED) break;
        ws.M[j] = val;
        ws.I[j] = val;
        hi = j;
        j++;
    }
    ws.M[hi + 1] = NEG_INF;
    ws.I[hi + 1] = NEG_INF;

    int bestScore = 0;
    int bestI = 0;
    int bestJ = 0;
    int totalMatches = 0;
    int totalMismatches = 0;
    int totalGaps = 0;

    for (int i = 1; i <= qAvail; ++i) {
        if (lo > hi) break;

        ubyte qBase = reverse ? query[qOrigin - i] : query[qOrigin + i - 1];
        int prevM = (lo == 0) ? (-GAP_OPEN - GAP_EXTEND * i) : NEG_INF;
        int prevD = NEG_INF;
        if (lo == 0) {
            ws.M[0] = prevM;
        }
        int rowDiagM = (lo == 0) ? 0 : ws.M[lo - 1];
        if (lo > 0) {
            // Shift boundary for left edge
            rowDiagM = ws.M[lo - 1];
            ws.M[lo - 1] = NEG_INF;
        }

        int newLo = sAvail + 1;
        int newHi = -1;
        int rowBest = NEG_INF;
        int colLimit = (hi + 1 <= sAvail) ? (hi + 1) : sAvail;

        // Extend one column past hi if gap insertion is still within X-drop
        int diagPrev = (lo == 0) ? (-GAP_OPEN - GAP_EXTEND * (i - 1)) : rowDiagM;
        if (i == 1 && lo == 0) diagPrev = 0;

        int D = NEG_INF;
        int colStart = (lo == 0) ? 1 : lo;
        if (lo == 0 && prevM >= bestScore - X_DROP_GAPPED) {
            newLo = 0;
            newHi = 0;
        }

        for (int col = colStart; col <= colLimit; ++col) {
            int curMTop = ws.M[col];
            int curITop = ws.I[col];

            // Insertion in query (gap in subject): from above (col)
            int iCand1 = (curMTop > NEG_INF / 2) ? (curMTop - GAP_OPEN - GAP_EXTEND) : NEG_INF;
            int iCand2 = (curITop > NEG_INF / 2) ? (curITop - GAP_EXTEND) : NEG_INF;
            int newI = (iCand1 > iCand2) ? iCand1 : iCand2;

            // Deletion in query (gap in query): from left (col - 1)
            int dCand1 = (prevM > NEG_INF / 2) ? (prevM - GAP_OPEN - GAP_EXTEND) : NEG_INF;
            int dCand2 = (prevD > NEG_INF / 2) ? (prevD - GAP_EXTEND) : NEG_INF;
            D = (dCand1 > dCand2) ? dCand1 : dCand2;

            // Match / mismatch along diagonal
            ubyte sBase = reverse ? subj[sOrigin - col] : subj[sOrigin + col - 1];
            int sub = (qBase == sBase) ? SCORE_MATCH : SCORE_MISMATCH;
            int diagScore = (diagPrev > NEG_INF / 2) ? (diagPrev + sub) : NEG_INF;

            int cellM = diagScore;
            if (newI > cellM) cellM = newI;
            if (D > cellM) cellM = D;

            diagPrev = curMTop;
            ws.M[col] = cellM;
            ws.I[col] = newI;
            prevM = cellM;
            prevD = D;

            if (cellM > rowBest) rowBest = cellM;
            if (cellM > bestScore) {
                bestScore = cellM;
                bestI = i;
                bestJ = col;
                if (cellM == diagScore) {
                    if (qBase == sBase) totalMatches++;
                    else totalMismatches++;
                } else {
                    totalGaps++;
                }
            }

            if (cellM >= bestScore - X_DROP_GAPPED) {
                if (col < newLo) newLo = col;
                newHi = col;
            }
        }

        if (newHi + 1 <= sAvail) {
            ws.M[newHi + 1] = NEG_INF;
            ws.I[newHi + 1] = NEG_INF;
        }
        lo = newLo;
        hi = newHi;
        if (rowBest < bestScore - X_DROP_GAPPED) break;
    }

    res.score = bestScore;
    res.qExt = bestI;
    res.sExt = bestJ;
    res.matches = totalMatches;
    res.mismatches = totalMismatches;
    res.gaps = totalGaps;
    return res;
}

/// Runs bidirectional gapped X-drop extension from an ungapped seed midpoint.
GappedHSP extendGappedFromSeed(
    ref GappedDPWorkspace ws,
    int contigId,
    const(ubyte)* query, int qLen,
    const(ubyte)* subj, int sLen,
    const(UngappedHSP) seed
) {
    GappedHalfResult left = extendGappedHalf(ws, query, qLen, subj, sLen, seed.qSeed, seed.sSeed, true);
    GappedHalfResult right = extendGappedHalf(ws, query, qLen, subj, sLen, seed.qSeed, seed.sSeed, false);

    GappedHSP outHsp;
    outHsp.contigId = contigId;
    outHsp.qStart = seed.qSeed - left.qExt;
    outHsp.qEnd = seed.qSeed + right.qExt;
    outHsp.sStart = seed.sSeed - left.sExt;
    outHsp.sEnd = seed.sSeed + right.sExt;
    outHsp.rawScore = left.score + right.score;
    outHsp.matches = left.matches + right.matches;
    outHsp.mismatches = left.mismatches + right.mismatches;
    outHsp.gaps = left.gaps + right.gaps;
    outHsp.bitscore = 0.0;
    return outHsp;
}
