module suffix_array;

import types;
import genome_sim;

// Memory64 STAR Suffix Array & 8-mer SAindex lookup table
__gshared uint[GENOME_LEN] gSA;
__gshared uint[GENOME_LEN] gRank;
__gshared uint[GENOME_LEN] gTmpRank;
__gshared uint[GENOME_LEN] gTmpSA;
__gshared uint[GENOME_LEN + 2] gCount;

// STAR SAi: compressed k-mer bucket bounds [lo, hi) in gSA for every 8-mer (65,536 buckets)
__gshared uint[SAI_SIZE] gSAiLo;
__gshared uint[SAI_SIZE] gSAiHi;

// Build exact Suffix Array via Manber-Myers O(N log N) prefix doubling with radix sort
// and construct STAR's 8-mer SAi bucket index in Memory64.
@nogc nothrow ulong buildSuffixArrayAndIndex() {
    enum size_t N = GENOME_LEN;

    // Step 1: Initial 1-character counting sort (alphabet 0..4)
    memset(&gCount[0], 0, 8 * uint.sizeof);
    for (size_t i = 0; i < N; i++) {
        uint c = cast(uint)gGenome[i] + 1;
        gRank[i] = c;
        gCount[c]++;
    }
    for (size_t i = 1; i <= 5; i++) {
        gCount[i] += gCount[i - 1];
    }
    for (size_t i = N; i > 0; i--) {
        size_t idx = i - 1;
        uint c = gRank[idx];
        gCount[c]--;
        gSA[gCount[c]] = cast(uint)idx;
    }

    // Re-rank initial 1-char equivalence classes
    gTmpRank[gSA[0]] = 1;
    uint classes = 1;
    for (size_t i = 1; i < N; i++) {
        if (gRank[gSA[i]] != gRank[gSA[i - 1]]) classes++;
        gTmpRank[gSA[i]] = classes;
    }
    memcpy(&gRank[0], &gTmpRank[0], N * uint.sizeof);

    // Step 2: Prefix doubling for k = 1, 2, 4, 8, ... < N
    for (size_t k = 1; k < N && classes < N; k <<= 1) {
        size_t maxKey = classes + 1;

        // Sort by second half rank: key = (i + k < N) ? gRank[i + k] : 0
        memset(&gCount[0], 0, (maxKey + 1) * uint.sizeof);
        for (size_t i = 0; i < N; i++) {
            uint key2 = (i + k < N) ? gRank[i + k] : 0;
            gCount[key2]++;
        }
        for (size_t i = 1; i <= maxKey; i++) {
            gCount[i] += gCount[i - 1];
        }
        for (size_t i = N; i > 0; i--) {
            size_t idx = i - 1;
            uint key2 = (idx + k < N) ? gRank[idx + k] : 0;
            gCount[key2]--;
            gTmpSA[gCount[key2]] = cast(uint)idx;
        }

        // Stable sort by first half rank: gRank[gTmpSA[i]]
        memset(&gCount[0], 0, (maxKey + 1) * uint.sizeof);
        for (size_t i = 0; i < N; i++) {
            gCount[gRank[gTmpSA[i]]]++;
        }
        for (size_t i = 1; i <= maxKey; i++) {
            gCount[i] += gCount[i - 1];
        }
        for (size_t i = N; i > 0; i--) {
            uint idx = gTmpSA[i - 1];
            uint key1 = gRank[idx];
            gCount[key1]--;
            gSA[gCount[key1]] = idx;
        }

        // Recompute compressed rank array
        gTmpRank[gSA[0]] = 1;
        classes = 1;
        for (size_t i = 1; i < N; i++) {
            uint a = gSA[i - 1];
            uint b = gSA[i];
            uint a1 = gRank[a];
            uint b1 = gRank[b];
            uint a2 = (a + k < N) ? gRank[a + k] : 0;
            uint b2 = (b + k < N) ? gRank[b + k] : 0;
            if (a1 != b1 || a2 != b2) classes++;
            gTmpRank[b] = classes;
        }
        memcpy(&gRank[0], &gTmpRank[0], N * uint.sizeof);
    }

    // Step 3: Build STAR 8-mer SAindex lookup table [gSAiLo[code], gSAiHi[code])
    memset(&gSAiLo[0], 0, SAI_SIZE * uint.sizeof);
    memset(&gSAiHi[0], 0, SAI_SIZE * uint.sizeof);

    for (uint i = 0; i < N; i++) {
        uint pos = gSA[i];
        if (pos + KMER_K > N) continue;
        uint code = 0;
        bool valid = true;
        for (uint j = 0; j < KMER_K; j++) {
            ubyte b = gGenome[pos + j];
            if (b >= 4) { valid = false; break; }
            code = (code << 2) | b;
        }
        if (!valid) continue;
        if (gSAiHi[code] == 0) {
            gSAiLo[code] = i;
        }
        gSAiHi[code] = i + 1;
    }

    // Return XXH64 checksum of constructed Memory64 Suffix Array
    return XXH64(&gSA[0], N * uint.sizeof, 0x5354415236345341UL);
}
