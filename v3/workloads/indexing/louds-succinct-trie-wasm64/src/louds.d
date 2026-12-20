module louds;

import core.simd;
import ldc.intrinsics;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* glorp_calloc(size_t nmemb, size_t size);
    void glorp_free(void* ptr);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

enum uint NOT_FOUND = 0xFFFFFFFFU;
enum uint SUPERBLOCK_WORDS = 8; // 8 * 64 = 512 bits per superblock

struct BitVec {
    ulong* words;
    uint* superRank1;   // cumulative 1-bits before each 512-bit superblock
    uint numBits;
    uint numWords;
    uint numSuperblocks;
}

pragma(inline, false)
uint simdPopcountRange(const(ulong)* words, uint wordCount) @nogc nothrow {
    const(ubyte)* bytes = cast(const(ubyte)*)words;
    uint nbytes = wordCount * 8;
    uint total = 0;
    uint i = 0;
    for (; i + 16 <= nbytes; i += 16) {
        ubyte16 v = *cast(const(ubyte16)*)(bytes + i);
        ubyte16 pop = llvm_ctpop(v);
        ulong lo = (cast(ulong2)pop)[0];
        ulong hi = (cast(ulong2)pop)[1];
        total += cast(uint)(((lo * 0x0101010101010101UL) >> 56) +
                            ((hi * 0x0101010101010101UL) >> 56));
    }
    for (; i < nbytes; i++) {
        total += cast(uint)llvm_ctpop(bytes[i]);
    }
    return total;
}

BitVec buildBitVec(const(ulong)* rawWords, uint numBits) @nogc nothrow {
    BitVec bv;
    bv.numBits = numBits;
    bv.numWords = (numBits + 63) / 64;
    if (bv.numWords == 0) bv.numWords = 1;
    // Pad to multiple of SUPERBLOCK_WORDS for safe SIMD128 16-byte loads
    uint allocWords = ((bv.numWords + SUPERBLOCK_WORDS - 1) / SUPERBLOCK_WORDS) * SUPERBLOCK_WORDS;
    bv.words = cast(ulong*)glorp_calloc(allocWords, ulong.sizeof);
    memcpy(bv.words, rawWords, bv.numWords * ulong.sizeof);

    bv.numSuperblocks = (bv.numWords + SUPERBLOCK_WORDS - 1) / SUPERBLOCK_WORDS;
    bv.superRank1 = cast(uint*)glorp_malloc((bv.numSuperblocks + 1) * uint.sizeof);

    uint cum = 0;
    for (uint sb = 0; sb < bv.numSuperblocks; sb++) {
        bv.superRank1[sb] = cum;
        cum += simdPopcountRange(bv.words + sb * SUPERBLOCK_WORDS, SUPERBLOCK_WORDS);
    }
    bv.superRank1[bv.numSuperblocks] = cum;
    return bv;
}

bool getBit(const ref BitVec bv, uint pos) @nogc nothrow {
    return ((bv.words[pos >> 6] >> (pos & 63)) & 1UL) != 0;
}

// Number of 1-bits in [0 .. pos] inclusive (0 <= pos < numBits)
uint rank1(const ref BitVec bv, uint pos) @nogc nothrow {
    uint wIdx = pos >> 6;
    uint sb = wIdx >> 3;
    uint r = bv.superRank1[sb];
    uint sbStart = sb << 3;
    for (uint w = sbStart; w < wIdx; w++) {
        r += cast(uint)llvm_ctpop(bv.words[w]);
    }
    uint bitOff = pos & 63;
    ulong mask = (bitOff == 63) ? ~0UL : ((1UL << (bitOff + 1)) - 1UL);
    r += cast(uint)llvm_ctpop(bv.words[wIdx] & mask);
    return r;
}

// Number of 0-bits in [0 .. pos] inclusive
uint rank0(const ref BitVec bv, uint pos) @nogc nothrow {
    return (pos + 1) - rank1(bv, pos);
}

// Select position of the k-th 1-bit (1-based: k >= 1)
uint select1(const ref BitVec bv, uint k) @nogc nothrow {
    // Binary search over superblocks
    uint lo = 0;
    uint hi = bv.numSuperblocks;
    while (lo + 1 < hi) {
        uint mid = (lo + hi) >> 1;
        if (bv.superRank1[mid] < k) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    uint rem = k - bv.superRank1[lo];
    uint w = lo << 3;
    uint endW = w + SUPERBLOCK_WORDS;
    if (endW > bv.numWords) endW = bv.numWords;
    while (w < endW) {
        uint c = cast(uint)llvm_ctpop(bv.words[w]);
        if (rem <= c) break;
        rem -= c;
        w++;
    }
    ulong word = bv.words[w];
    while (rem > 1) {
        word &= word - 1UL;
        rem--;
    }
    return (w << 6) + cast(uint)llvm_cttz(word, true);
}

// Select position of the k-th 0-bit (1-based: k >= 1)
uint select0(const ref BitVec bv, uint k) @nogc nothrow {
    uint lo = 0;
    uint hi = bv.numSuperblocks;
    while (lo + 1 < hi) {
        uint mid = (lo + hi) >> 1;
        uint zerosBefore = (mid << 9) - bv.superRank1[mid];
        if (zerosBefore < k) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    uint zerosInPrefix = (lo << 9) - bv.superRank1[lo];
    uint rem = k - zerosInPrefix;
    uint w = lo << 3;
    uint endW = w + SUPERBLOCK_WORDS;
    if (endW > bv.numWords) endW = bv.numWords;
    while (w < endW) {
        uint c0 = 64 - cast(uint)llvm_ctpop(bv.words[w]);
        if (rem <= c0) break;
        rem -= c0;
        w++;
    }
    ulong zword = ~bv.words[w];
    while (rem > 1) {
        zword &= zword - 1UL;
        rem--;
    }
    return (w << 6) + cast(uint)llvm_cttz(zword, true);
}

struct KeyEntry {
    const(ubyte)* ptr;
    uint len;
    uint valueId;
}

struct BfsRange {
    uint startIdx;
    uint endIdx; // exclusive
    uint depth;
}

struct LoudsTrie {
    BitVec louds;
    BitVec isTerminal;
    ubyte* labels;      // 1-based by nodeId: labels[nodeId]
    uint* termValues;   // indexed by (rank1(isTerminal, nodeId) - 1)
    uint numNodes;      // includes root nodeId = 1
    uint numTerminals;
}

private void pushBit(ulong* buf, ref uint bitLen, bool val) @nogc nothrow {
    if (val) {
        buf[bitLen >> 6] |= (1UL << (bitLen & 63));
    }
    bitLen++;
}

// Build LOUDS trie from lexicographically sorted, unique KeyEntry[0..nKeys]
LoudsTrie buildLoudsTrie(const(KeyEntry)* keys, uint nKeys) @nogc nothrow {
    // Upper bound on nodes = sum of key lengths + 2
    uint totalBytes = 0;
    for (uint i = 0; i < nKeys; i++) {
        totalBytes += keys[i].len;
    }
    uint maxNodes = totalBytes + 4;
    uint maxLoudsWords = (maxNodes * 2 + 64) / 64 + 8;
    uint maxTermWords = (maxNodes + 64) / 64 + 8;

    ulong* rawLouds = cast(ulong*)glorp_calloc(maxLoudsWords, ulong.sizeof);
    ulong* rawTerm = cast(ulong*)glorp_calloc(maxTermWords, ulong.sizeof);
    ubyte* labels = cast(ubyte*)glorp_calloc(maxNodes, ubyte.sizeof);
    uint* termValues = cast(uint*)glorp_malloc((nKeys + 1) * uint.sizeof);
    BfsRange* queue = cast(BfsRange*)glorp_malloc(maxNodes * BfsRange.sizeof);

    uint loudsBits = 0;
    // Super-root: 10 (node 1 is the root)
    pushBit(rawLouds, loudsBits, true);
    pushBit(rawLouds, loudsBits, false);

    uint qHead = 0;
    uint qTail = 0;
    queue[qTail++] = BfsRange(0, nKeys, 0);

    uint nodeCount = 1; // node 1 is root
    uint termCount = 0;

    while (qHead < qTail) {
        BfsRange cur = queue[qHead++];
        uint nodeId = qHead; // 1-based BFS order matches queue pop order
        uint idx = cur.startIdx;

        // Check if a key terminates exactly at this node (first entry in sorted range has len == depth)
        if (idx < cur.endIdx && keys[idx].len == cur.depth) {
            rawTerm[nodeId >> 6] |= (1UL << (nodeId & 63));
            termValues[termCount++] = keys[idx].valueId;
            idx++;
        }

        // Partition remaining keys in [idx..cur.endIdx) by byte at cur.depth
        while (idx < cur.endIdx) {
            ubyte ch = keys[idx].ptr[cur.depth];
            uint gStart = idx;
            idx++;
            while (idx < cur.endIdx && keys[idx].ptr[cur.depth] == ch) {
                idx++;
            }
            nodeCount++;
            labels[nodeCount] = ch;
            pushBit(rawLouds, loudsBits, true);
            queue[qTail++] = BfsRange(gStart, idx, cur.depth + 1);
        }
        // End of this node's children list
        pushBit(rawLouds, loudsBits, false);
    }

    LoudsTrie trie;
    trie.louds = buildBitVec(rawLouds, loudsBits);
    trie.isTerminal = buildBitVec(rawTerm, nodeCount + 1);
    trie.labels = labels;
    trie.termValues = termValues;
    trie.numNodes = nodeCount;
    trie.numTerminals = termCount;

    glorp_free(rawLouds);
    glorp_free(rawTerm);
    glorp_free(queue);
    return trie;
}

// Return child range [firstChild, childCount] for nodeId (1-based)
void getChildrenRange(const ref LoudsTrie trie, uint nodeId, out uint firstChild, out uint count) @nogc nothrow {
    uint startPos = select0(trie.louds, nodeId) + 1;
    uint endPos = select0(trie.louds, nodeId + 1);
    count = endPos - startPos;
    if (count == 0) {
        firstChild = 0;
    } else {
        firstChild = startPos + 1 - nodeId;
    }
}

uint findChild(const ref LoudsTrie trie, uint nodeId, ubyte ch) @nogc nothrow {
    uint firstChild = 0;
    uint count = 0;
    getChildrenRange(trie, nodeId, firstChild, count);
    if (count == 0) return 0;

    // Binary search over sorted contiguous child edge labels
    uint lo = 0;
    uint hi = count;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        ubyte label = trie.labels[firstChild + mid];
        if (label < ch) {
            lo = mid + 1;
        } else if (label > ch) {
            hi = mid;
        } else {
            return firstChild + mid;
        }
    }
    return 0;
}

uint parentNode(const ref LoudsTrie trie, uint nodeId) @nogc nothrow {
    if (nodeId <= 1) return 0;
    uint pos = select1(trie.louds, nodeId);
    return rank0(trie.louds, pos);
}

uint lookupKey(const ref LoudsTrie trie, const(ubyte)* key, uint len, out uint outNodeId) @nogc nothrow {
    uint cur = 1;
    for (uint i = 0; i < len; i++) {
        cur = findChild(trie, cur, key[i]);
        if (cur == 0) {
            outNodeId = 0;
            return NOT_FOUND;
        }
    }
    outNodeId = cur;
    if (!getBit(trie.isTerminal, cur)) {
        return NOT_FOUND;
    }
    uint tIdx = rank1(trie.isTerminal, cur) - 1;
    return trie.termValues[tIdx];
}

// Reconstruct key string by walking parent pointers up to root
uint reconstructKey(const ref LoudsTrie trie, uint nodeId, ubyte* outBuf, uint maxLen) @nogc nothrow {
    uint len = 0;
    uint cur = nodeId;
    while (cur > 1 && len < maxLen) {
        outBuf[len++] = trie.labels[cur];
        cur = parentNode(trie, cur);
    }
    for (uint i = 0; i < len / 2; i++) {
        ubyte tmp = outBuf[i];
        outBuf[i] = outBuf[len - 1 - i];
        outBuf[len - 1 - i] = tmp;
    }
    return len;
}

// Count and hash all terminals in subtree rooted at prefix
uint countPrefixSubtree(const ref LoudsTrie trie, const(ubyte)* prefix, uint plen, ref ulong hashOut) @nogc nothrow {
    uint cur = 1;
    for (uint i = 0; i < plen; i++) {
        cur = findChild(trie, cur, prefix[i]);
        if (cur == 0) return 0;
    }

    uint* stack = cast(uint*)glorp_malloc((trie.numNodes + 1) * uint.sizeof);
    uint sp = 0;
    stack[sp++] = cur;
    uint hits = 0;

    while (sp > 0) {
        uint u = stack[--sp];
        if (getBit(trie.isTerminal, u)) {
            uint tIdx = rank1(trie.isTerminal, u) - 1;
            uint val = trie.termValues[tIdx];
            hashOut = (hashOut ^ cast(ulong)val) * 1099511628211UL;
            hits++;
        }
        uint firstChild = 0;
        uint cnt = 0;
        getChildrenRange(trie, u, firstChild, cnt);
        for (uint c = 0; c < cnt; c++) {
            stack[sp++] = firstChild + c;
        }
    }
    glorp_free(stack);
    return hits;
}
