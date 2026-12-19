module kmer_index;

import types;

@nogc nothrow:

/// 11-mer lookup index with 22-bit exact word keys hashed into 65,536 buckets
/// plus homopolymer/dinucleotide low-complexity DUST masking.
struct KmerIndex11 {
    int[HASH_BUCKETS] bucketHead;
    int[MAX_QUERY_LEN] nextPos;
    uint[MAX_QUERY_LEN] kmerCode;
    ubyte[MAX_QUERY_LEN] isMasked;
    int queryLen;

    void clear(int qLen) @nogc nothrow {
        queryLen = qLen;
        for (int i = 0; i < HASH_BUCKETS; ++i) {
            bucketHead[i] = -1;
        }
        for (int i = 0; i < qLen; ++i) {
            nextPos[i] = -1;
            kmerCode[i] = 0;
            isMasked[i] = 0;
        }
    }
}

pragma(inline, true)
uint hashKmer22(uint code) {
    uint x = code * 0x9E3779B1u;
    return (x ^ (x >> 16)) & HASH_MASK;
}

/// Checks if an 11-mer has low sequence complexity (e.g., >= 8 of one base or <= 2 distinct dinucleotides).
bool isLowComplexity11(uint code) {
    int[4] baseCnt = [0, 0, 0, 0];
    uint tmp = code;
    for (int i = 0; i < KMER_W; ++i) {
        baseCnt[tmp & 3u]++;
        tmp >>= 2;
    }
    foreach (c; baseCnt) {
        if (c >= 8) return true;
    }
    // Check 2-bp tandem repeat period (e.g. ATATATATATA)
    uint period2 = code ^ (code >> 4);
    if ((period2 & 0x3FFFu) == 0u) return true;
    return false;
}

void buildKmerIndex(ref KmerIndex11 idx, const(ubyte)* query, int qLen) {
    idx.clear(qLen);
    if (qLen < KMER_W) return;

    uint rolling = 0;
    const uint mask22 = (1u << (2 * KMER_W)) - 1u;

    for (int i = 0; i < qLen; ++i) {
        rolling = ((rolling << 2) | (cast(uint) query[i] & 3u)) & mask22;
        if (i + 1 >= KMER_W) {
            int pos = i + 1 - KMER_W;
            idx.kmerCode[pos] = rolling;
            if (isLowComplexity11(rolling)) {
                idx.isMasked[pos] = 1;
            } else {
                uint b = hashKmer22(rolling);
                idx.nextPos[pos] = idx.bucketHead[b];
                idx.bucketHead[b] = pos;
            }
        }
    }
}
