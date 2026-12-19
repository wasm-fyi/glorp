module pricing;

import core.simd;
import types;

@nogc nothrow:

/// Initialize block-search & candidate-list pricing parameters from arc count
void initPricing(ref SimplexWorkspace ws) {
    int m = ws.numArcs;
    // Pad tail up to multiple of 4 so 4-wide SIMD128 scans never read garbage
    int padEnd = (m + 3) & ~3;
    for (int e = m; e < padEnd; ++e) {
        ws.source[e] = 0;
        ws.target[e] = 0;
        ws.cost[e] = 0;
        ws.state[e] = STATE_TREE;
        ws.cap[e] = 0;
        ws.flow[e] = 0;
    }

    // Approximate sqrt(m) for block size (LEMON-style tuning: clamp to [32, 256], multiple of 4)
    int s = 1;
    while (s * s < m) s++;
    int blk = s;
    if (blk < 32) blk = 32;
    if (blk > 256) blk = 256;
    ws.blockSize = (blk + 3) & ~3;

    // Candidate list sizing (Altering Candidate List strategy)
    int cl = m / 20;
    if (cl < 24) cl = 24;
    if (cl > 192) cl = 192;
    ws.candListSize = cl;

    int minor = cl / 8;
    if (minor < 4) minor = 4;
    if (minor > 24) minor = 24;
    ws.candMinorLimit = minor;

    ws.nextArc = 0;
    ws.candCount = 0;
    ws.candMinorCount = 0;
}

/// Evaluate 4 arcs at once using SIMD128 int4 arithmetic:
///   signed_rc[k] = state[e+k] * (cost[e+k] + pi[source[e+k]] - pi[target[e+k]])
pragma(inline, true)
int4 evalReducedCost4(const ref SimplexWorkspace ws, int e) {
    int4 vCost = *cast(const(int4)*)&ws.cost[e];
    int4 vState = *cast(const(int4)*)&ws.state[e];
    int4 vPiU = makeInt4(
        ws.pi[ws.source[e]],
        ws.pi[ws.source[e + 1]],
        ws.pi[ws.source[e + 2]],
        ws.pi[ws.source[e + 3]]
    );
    int4 vPiV = makeInt4(
        ws.pi[ws.target[e]],
        ws.pi[ws.target[e + 1]],
        ws.pi[ws.target[e + 2]],
        ws.pi[ws.target[e + 3]]
    );
    return vState * (vCost + vPiU - vPiV);
}

/// Block-Search Pricing with SIMD128 4-wide reduced-cost scanning.
/// Scans circularly in blocks of `blockSize` arcs, returning the most negative
/// arc in the first block that contains any improving arc, or -1 if optimal.
int findEnteringArcBlockSIMD(ref SimplexWorkspace ws, ref int pricingScans) {
    const int m = ws.numArcs;
    const int mAligned = (m + 3) & ~3;
    const int blk = ws.blockSize;

    int bestArc = -1;
    int bestRc = 0;
    int scanned = 0;
    int e = ws.nextArc & ~3;
    if (e >= mAligned) e = 0;

    int blockRem = blk;

    while (scanned < mAligned) {
        int4 vRc = evalReducedCost4(ws, e);
        int r0 = vRc.array[0];
        int r1 = vRc.array[1];
        int r2 = vRc.array[2];
        int r3 = vRc.array[3];

        // Quick reject via bitwise OR of sign bits (if all 4 are >= 0, none can beat bestRc <= 0)
        if (((r0 | r1 | r2 | r3) < 0)) {
            if (r0 < bestRc) { bestRc = r0; bestArc = e; }
            if (r1 < bestRc) { bestRc = r1; bestArc = e + 1; }
            if (r2 < bestRc) { bestRc = r2; bestArc = e + 2; }
            if (r3 < bestRc) { bestRc = r3; bestArc = e + 3; }
        }

        e += 4;
        if (e >= mAligned) e = 0;
        scanned += 4;
        blockRem -= 4;

        if (blockRem <= 0) {
            pricingScans++;
            if (bestArc != -1) {
                ws.nextArc = e;
                return bestArc;
            }
            blockRem = blk;
        }
    }

    pricingScans++;
    if (bestArc != -1) {
        ws.nextArc = e;
    }
    return bestArc;
}

/// Altering Candidate List Pricing with SIMD128 Major Iteration Refill.
int findEnteringArcCandidateSIMD(ref SimplexWorkspace ws, ref int pricingScans) {
    // Minor iteration: re-evaluate cached candidate list and pick most negative
    if (ws.candCount > 0 && ws.candMinorCount < ws.candMinorLimit) {
        int bestArc = -1;
        int bestRc = 0;
        int writeIdx = 0;

        for (int i = 0; i < ws.candCount; ++i) {
            int e = ws.candList[i];
            int st = ws.state[e];
            if (st == STATE_TREE) continue;
            int rc = st * (ws.cost[e] + ws.pi[ws.source[e]] - ws.pi[ws.target[e]]);
            if (rc < 0) {
                ws.candList[writeIdx++] = e;
                if (rc < bestRc) {
                    bestRc = rc;
                    bestArc = e;
                }
            }
        }
        ws.candCount = writeIdx;
        if (bestArc != -1) {
            ws.candMinorCount++;
            return bestArc;
        }
    }

    // Major iteration: refill candidate list using SIMD128 4-wide sweeps
    ws.candCount = 0;
    ws.candMinorCount = 0;

    const int m = ws.numArcs;
    const int mAligned = (m + 3) & ~3;
    const int limit = ws.candListSize;

    int bestArc = -1;
    int bestRc = 0;
    int scanned = 0;
    int e = ws.nextArc & ~3;
    if (e >= mAligned) e = 0;

    while (scanned < mAligned && ws.candCount < limit) {
        int4 vRc = evalReducedCost4(ws, e);
        int r0 = vRc.array[0];
        int r1 = vRc.array[1];
        int r2 = vRc.array[2];
        int r3 = vRc.array[3];

        if ((r0 | r1 | r2 | r3) < 0) {
            if (r0 < 0 && ws.candCount < limit) {
                ws.candList[ws.candCount++] = e;
                if (r0 < bestRc) { bestRc = r0; bestArc = e; }
            }
            if (r1 < 0 && ws.candCount < limit) {
                ws.candList[ws.candCount++] = e + 1;
                if (r1 < bestRc) { bestRc = r1; bestArc = e + 1; }
            }
            if (r2 < 0 && ws.candCount < limit) {
                ws.candList[ws.candCount++] = e + 2;
                if (r2 < bestRc) { bestRc = r2; bestArc = e + 2; }
            }
            if (r3 < 0 && ws.candCount < limit) {
                ws.candList[ws.candCount++] = e + 3;
                if (r3 < bestRc) { bestRc = r3; bestArc = e + 3; }
            }
        }

        e += 4;
        if (e >= mAligned) e = 0;
        scanned += 4;
    }

    pricingScans++;
    ws.nextArc = e;
    return bestArc;
}

/// Dispatch to active pricing strategy
int findEnteringArc(ref SimplexWorkspace ws, ref int pricingScans) {
    if (ws.strategy == PricingStrategy.CANDIDATE_LIST_SIMD) {
        return findEnteringArcCandidateSIMD(ws, pricingScans);
    }
    return findEnteringArcBlockSIMD(ws, pricingScans);
}
