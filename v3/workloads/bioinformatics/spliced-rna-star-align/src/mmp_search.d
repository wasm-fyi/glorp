module mmp_search;

import types;
import genome_sim;
import suffix_array;

// Compare suffix gGenome[saPos .. ] against query[0 .. len) starting at known LCP lcp
// Returns negative if suffix < query, 0 if suffix matches query[0..len), positive if suffix > query
// Also updates matchLen with exact common prefix length found.
@nogc nothrow int compareSuffix(uint saPos, const ubyte* query, size_t qLen, size_t knownLcp, out size_t matchLen) {
    size_t l = knownLcp;
    while (l < qLen) {
        ubyte gb = (saPos + l < GENOME_LEN) ? gGenome[saPos + l] : BASE_N;
        ubyte qb = query[l];
        if (gb != qb) {
            matchLen = l;
            return cast(int)gb - cast(int)qb;
        }
        l++;
    }
    matchLen = l;
    return 0;
}

// Find Maximal Mappable Prefix (MMP) of read[rStart .. READ_LEN) in Memory64 SA + SAi.
// Returns (mmpLen, saLo, saHi).
@nogc nothrow size_t searchMMP(
    const ubyte* readSeq,
    size_t rStart,
    out uint outLo,
    out uint outHi) {

    size_t rem = READ_LEN - rStart;
    const ubyte* q = readSeq + rStart;
    uint lo = 0;
    uint hi = cast(uint)GENOME_LEN;
    size_t prefixMatched = 0;

    // Fast STAR SAindex lookup on 8-mer prefix when >= 8 bases remain
    if (rem >= KMER_K) {
        uint code = 0;
        bool ok = true;
        for (size_t j = 0; j < KMER_K; j++) {
            ubyte b = q[j];
            if (b >= 4) { ok = false; break; }
            code = (code << 2) | b;
        }
        if (ok && gSAiHi[code] > gSAiLo[code]) {
            lo = gSAiLo[code];
            hi = gSAiHi[code];
            prefixMatched = KMER_K;
        } else {
            // 8-mer does not exist in genome -> binary search shorter MMP (< 8 bp)
            outLo = 0;
            outHi = 0;
            return 0;
        }
    } else {
        outLo = 0;
        outHi = 0;
        return 0;
    }

    // Refine SA interval [lo, hi) character-by-character beyond 8-mer via binary search
    // until extending further yields an empty interval -> that length is the exact MMP!
    size_t curL = prefixMatched;
    while (curL < rem) {
        ubyte target = q[curL];

        // Binary search lower bound for gGenome[gSA[mid] + curL] >= target
        uint l = lo, r = hi;
        while (l < r) {
            uint mid = l + ((r - l) >> 1);
            uint pos = gSA[mid];
            ubyte gb = (pos + curL < GENOME_LEN) ? gGenome[pos + curL] : BASE_N;
            if (gb < target) l = mid + 1;
            else r = mid;
        }
        uint newLo = l;

        // Binary search upper bound for gGenome[gSA[mid] + curL] > target
        r = hi;
        while (l < r) {
            uint mid = l + ((r - l) >> 1);
            uint pos = gSA[mid];
            ubyte gb = (pos + curL < GENOME_LEN) ? gGenome[pos + curL] : BASE_N;
            if (gb <= target) l = mid + 1;
            else r = mid;
        }
        uint newHi = l;

        if (newLo >= newHi) {
            // Cannot extend further: curL is the exact Maximal Mappable Prefix length!
            break;
        }
        lo = newLo;
        hi = newHi;
        curL++;
    }

    outLo = lo;
    outHi = hi;
    return curL;
}

// Run STAR iterative MMP seed search on one strand (fwd or revcomp) of a read.
@nogc nothrow size_t collectStrandMMPs(
    const ubyte* seq,
    ubyte strand,
    Seed* outSeeds,
    size_t seedCount) {

    size_t rPos = 0;
    enum size_t MIN_SEED_LEN = 11;

    while (rPos + KMER_K <= READ_LEN && seedCount < MAX_SEEDS_READ) {
        uint lo = 0, hi = 0;
        size_t mmpLen = searchMMP(seq, rPos, lo, hi);

        if (mmpLen >= MIN_SEED_LEN && hi > lo) {
            uint mult = hi - lo;
            if (mult <= MAX_MULTI_LOCI) {
                ubyte anchor = (mult <= 2 && mmpLen >= 16) ? 1 : 0;
                // Signed seed length bias stored in short (exercises sign-ext!)
                short bias = cast(short)(cast(int)mmpLen - 16);
                for (uint k = lo; k < hi && seedCount < MAX_SEEDS_READ; k++) {
                    Seed* s = &outSeeds[seedCount++];
                    s.readPos   = cast(ushort)rPos;
                    s.matchLen  = cast(ushort)mmpLen;
                    s.genomePos = gSA[k];
                    s.strand    = strand;
                    s.isAnchor  = anchor;
                    s.scoreBias = bias;
                }
            }
            // STAR re-seeding rule: advance to end of MMP (step +1 if at mismatch)
            // If MMP is long (>= 20), also allow slight overlap step if near read end
            size_t step = mmpLen;
            if (rPos + step < READ_LEN && READ_LEN - (rPos + step) < MIN_SEED_LEN) {
                // Ensure we also probe the final tail bases for short-overhang splice anchors!
                if (READ_LEN > MIN_SEED_LEN + 2 && rPos < READ_LEN - MIN_SEED_LEN) {
                    rPos = READ_LEN - MIN_SEED_LEN;
                    continue;
                }
            }
            rPos += step;
        } else {
            // Advance by 2 bp on unmapped / SNP-disrupted prefix
            rPos += 2;
        }
    }
    return seedCount;
}

// Find all MMP seeds across both forward and reverse-complement orientations of a read.
@nogc nothrow size_t findReadMMPs(
    const ubyte* fwdRead,
    ubyte* rcRead,
    Seed* outSeeds) {

    // Build reverse-complement read
    for (size_t i = 0; i < READ_LEN; i++) {
        rcRead[i] = compBase(fwdRead[READ_LEN - 1 - i]);
    }

    size_t count = 0;
    count = collectStrandMMPs(fwdRead, 0, outSeeds, count);
    count = collectStrandMMPs(rcRead,  1, outSeeds, count);
    return count;
}
