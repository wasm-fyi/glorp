module roaring;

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

enum ubyte KIND_ARRAY  = 1;
enum ubyte KIND_BITSET = 2;
enum ubyte KIND_RUN    = 3;

enum size_t ARRAY_MAX_CARD = 4096;
enum size_t BITSET_WORDS   = 1024; // 1024 * 8 bytes = 8192 bytes
enum size_t RUN_MAX_RUNS   = 2048;

struct RleRun {
    ushort start;
    ushort lenMinus1;
}

struct Container {
    ubyte kind;
    uint cardinality;
    uint length; // array element count or run count; unused for bitset
    ushort* arr;
    ulong* bits;
    RleRun* runs;
}

/* SIMD128 byte-popcount helper: maps to Wasm i8x16.popcnt + widening pairwise adds */
pragma(inline, false)
uint simdPopcount1024(const(ulong)* words, size_t wordCount) @nogc nothrow {
    const(ubyte)* bytes = cast(const(ubyte)*)words;
    size_t nbytes = wordCount * 8;
    uint total = 0;
    size_t i = 0;
    for (; i + 16 <= nbytes; i += 16) {
        ubyte16 v = *cast(const(ubyte16)*)(bytes + i);
        ubyte16 pop = llvm_ctpop(v);
        // Horizontal sum of 16 byte popcounts
        ulong lo = (cast(ulong2)pop)[0];
        ulong hi = (cast(ulong2)pop)[1];
        // Sum 8 bytes via multiply-by-0x0101010101010101 >> 56
        total += cast(uint)(((lo * 0x0101010101010101UL) >> 56) +
                            ((hi * 0x0101010101010101UL) >> 56));
    }
    for (; i < nbytes; i++) {
        total += cast(uint)llvm_ctpop(bytes[i]);
    }
    return total;
}

Container makeArrayContainer(uint cap) @nogc nothrow {
    Container c;
    c.kind = KIND_ARRAY;
    c.cardinality = 0;
    c.length = 0;
    c.arr = cast(ushort*)glorp_malloc(cap * ushort.sizeof);
    c.bits = null;
    c.runs = null;
    return c;
}

Container makeBitsetContainer() @nogc nothrow {
    Container c;
    c.kind = KIND_BITSET;
    c.cardinality = 0;
    c.length = BITSET_WORDS;
    c.arr = null;
    c.bits = cast(ulong*)glorp_calloc(BITSET_WORDS, ulong.sizeof);
    c.runs = null;
    return c;
}

Container makeRunContainer(uint maxRuns) @nogc nothrow {
    Container c;
    c.kind = KIND_RUN;
    c.cardinality = 0;
    c.length = 0;
    c.arr = null;
    c.bits = null;
    c.runs = cast(RleRun*)glorp_malloc(maxRuns * RleRun.sizeof);
    return c;
}

Container cloneContainer(const ref Container src) @nogc nothrow {
    if (src.kind == KIND_ARRAY) {
        Container c = makeArrayContainer(ARRAY_MAX_CARD);
        c.cardinality = src.cardinality;
        c.length = src.length;
        memcpy(c.arr, src.arr, src.length * ushort.sizeof);
        return c;
    } else if (src.kind == KIND_BITSET) {
        Container c = makeBitsetContainer();
        c.cardinality = src.cardinality;
        memcpy(c.bits, src.bits, BITSET_WORDS * ulong.sizeof);
        return c;
    } else {
        Container c = makeRunContainer(RUN_MAX_RUNS);
        c.cardinality = src.cardinality;
        c.length = src.length;
        memcpy(c.runs, src.runs, src.length * RleRun.sizeof);
        return c;
    }
}

Container arrayToBitset(const ref Container a) @nogc nothrow {
    Container b = makeBitsetContainer();
    for (uint i = 0; i < a.length; i++) {
        ushort v = a.arr[i];
        b.bits[v >> 6] |= (1UL << (v & 63));
    }
    b.cardinality = a.cardinality;
    return b;
}

Container bitsetToArray(const ref Container b) @nogc nothrow {
    Container a = makeArrayContainer(ARRAY_MAX_CARD);
    uint n = 0;
    for (uint w = 0; w < BITSET_WORDS; w++) {
        ulong word = b.bits[w];
        while (word != 0) {
            uint bit = cast(uint)llvm_cttz(word, true);
            a.arr[n++] = cast(ushort)((w << 6) | bit);
            word &= word - 1;
        }
    }
    a.length = n;
    a.cardinality = n;
    return a;
}

Container runToArray(const ref Container r) @nogc nothrow {
    Container a = makeArrayContainer(ARRAY_MAX_CARD);
    uint n = 0;
    for (uint i = 0; i < r.length; i++) {
        uint start = r.runs[i].start;
        uint end = start + r.runs[i].lenMinus1;
        for (uint v = start; v <= end; v++) {
            a.arr[n++] = cast(ushort)v;
        }
    }
    a.length = n;
    a.cardinality = n;
    return a;
}

Container runToBitset(const ref Container r) @nogc nothrow {
    Container b = makeBitsetContainer();
    for (uint i = 0; i < r.length; i++) {
        uint start = r.runs[i].start;
        uint end = start + r.runs[i].lenMinus1;
        for (uint v = start; v <= end; v++) {
            b.bits[v >> 6] |= (1UL << (v & 63));
        }
    }
    b.cardinality = r.cardinality;
    return b;
}

uint countRunsInArray(const ref Container a) @nogc nothrow {
    if (a.length == 0) return 0;
    uint runs = 1;
    for (uint i = 1; i < a.length; i++) {
        if (cast(uint)a.arr[i] != cast(uint)a.arr[i - 1] + 1) runs++;
    }
    return runs;
}

uint countRunsInBitset(const ref Container b) @nogc nothrow {
    uint numRuns = 0;
    ulong prevTail = 0;
    for (uint w = 0; w < BITSET_WORDS; w++) {
        ulong word = b.bits[w];
        ulong shifted = (word << 1) | prevTail;
        ulong starts = word & ~shifted;
        numRuns += cast(uint)llvm_ctpop(starts);
        prevTail = word >> 63;
    }
    return numRuns;
}

Container runOptimize(const ref Container src) @nogc nothrow {
    if (src.kind == KIND_ARRAY) {
        uint runs = countRunsInArray(src);
        uint arrayBytes = 2 + 2 * src.length;
        uint runBytes = 2 + 4 * runs;
        if (runBytes < arrayBytes && runs <= RUN_MAX_RUNS) {
            Container r = makeRunContainer(RUN_MAX_RUNS);
            uint k = 0;
            uint start = src.arr[0];
            uint prev = start;
            for (uint i = 1; i < src.length; i++) {
                uint cur = src.arr[i];
                if (cur == prev + 1) {
                    prev = cur;
                } else {
                    r.runs[k++] = RleRun(cast(ushort)start, cast(ushort)(prev - start));
                    start = cur;
                    prev = cur;
                }
            }
            r.runs[k++] = RleRun(cast(ushort)start, cast(ushort)(prev - start));
            r.length = k;
            r.cardinality = src.cardinality;
            return r;
        }
        return cloneContainer(src);
    } else if (src.kind == KIND_BITSET) {
        uint runs = countRunsInBitset(src);
        uint runBytes = 2 + 4 * runs;
        uint card = simdPopcount1024(src.bits, BITSET_WORDS);
        uint arrayBytes = card <= ARRAY_MAX_CARD ? (2 + 2 * card) : 999999;
        if (runBytes < 8192 && runBytes <= arrayBytes && runs <= RUN_MAX_RUNS) {
            Container r = makeRunContainer(RUN_MAX_RUNS);
            uint k = 0;
            bool inRun = false;
            uint runStart = 0;
            for (uint w = 0; w < BITSET_WORDS; w++) {
                ulong word = src.bits[w];
                if (word == 0) {
                    if (inRun) {
                        r.runs[k++] = RleRun(cast(ushort)runStart, cast(ushort)((w << 6) - 1 - runStart));
                        inRun = false;
                    }
                    continue;
                }
                if (word == ~0UL) {
                    if (!inRun) {
                        inRun = true;
                        runStart = w << 6;
                    }
                    continue;
                }
                for (uint b = 0; b < 64; b++) {
                    bool set = ((word >> b) & 1UL) != 0;
                    uint idx = (w << 6) | b;
                    if (set && !inRun) {
                        inRun = true;
                        runStart = idx;
                    } else if (!set && inRun) {
                        r.runs[k++] = RleRun(cast(ushort)runStart, cast(ushort)(idx - 1 - runStart));
                        inRun = false;
                    }
                }
            }
            if (inRun) {
                r.runs[k++] = RleRun(cast(ushort)runStart, cast(ushort)(65535 - runStart));
            }
            r.length = k;
            r.cardinality = card;
            return r;
        }
        if (card <= ARRAY_MAX_CARD) {
            return bitsetToArray(src);
        }
        Container c = cloneContainer(src);
        c.cardinality = card;
        return c;
    } else {
        uint runBytes = 2 + 4 * src.length;
        uint arrayBytes = src.cardinality <= ARRAY_MAX_CARD ? (2 + 2 * src.cardinality) : 999999;
        if (arrayBytes <= runBytes && arrayBytes < 8192) {
            return runToArray(src);
        } else if (8192 < runBytes && src.cardinality > ARRAY_MAX_CARD) {
            return runToBitset(src);
        }
        return cloneContainer(src);
    }
}

void addValueToContainer(ref Container c, ushort x) @nogc nothrow {
    if (c.kind == KIND_BITSET) {
        ulong mask = 1UL << (x & 63);
        if ((c.bits[x >> 6] & mask) == 0) {
            c.bits[x >> 6] |= mask;
            c.cardinality++;
        }
        return;
    }
    if (c.kind == KIND_RUN) {
        c = (c.cardinality <= ARRAY_MAX_CARD) ? runToArray(c) : runToBitset(c);
        addValueToContainer(c, x);
        return;
    }
    // KIND_ARRAY binary search
    uint lo = 0;
    uint hi = c.length;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (c.arr[mid] < x) lo = mid + 1;
        else hi = mid;
    }
    if (lo < c.length && c.arr[lo] == x) return;
    if (c.length >= ARRAY_MAX_CARD) {
        c = arrayToBitset(c);
        addValueToContainer(c, x);
        return;
    }
    for (uint i = c.length; i > lo; i--) {
        c.arr[i] = c.arr[i - 1];
    }
    c.arr[lo] = x;
    c.length++;
    c.cardinality++;
}

void addRangeToContainer(ref Container c, ushort start, ushort end) @nogc nothrow {
    if (start > end) return;
    if (c.kind == KIND_ARRAY && (c.length + (end - start + 1)) <= ARRAY_MAX_CARD) {
        for (uint v = start; v <= end; v++) {
            addValueToContainer(c, cast(ushort)v);
        }
        return;
    }
    if (c.kind != KIND_BITSET) {
        c = (c.kind == KIND_ARRAY) ? arrayToBitset(c) : runToBitset(c);
    }
    for (uint v = start; v <= end; v++) {
        ulong mask = 1UL << (v & 63);
        if ((c.bits[v >> 6] & mask) == 0) {
            c.bits[v >> 6] |= mask;
            c.cardinality++;
        }
    }
}

bool containerContains(const ref Container c, ushort x) @nogc nothrow {
    if (c.kind == KIND_ARRAY) {
        uint lo = 0, hi = c.length;
        while (lo < hi) {
            uint mid = (lo + hi) >> 1;
            if (c.arr[mid] < x) lo = mid + 1;
            else if (c.arr[mid] > x) hi = mid;
            else return true;
        }
        return false;
    } else if (c.kind == KIND_BITSET) {
        return ((c.bits[x >> 6] >> (x & 63)) & 1UL) != 0;
    } else {
        uint lo = 0, hi = c.length;
        while (lo < hi) {
            uint mid = (lo + hi) >> 1;
            uint s = c.runs[mid].start;
            uint e = s + c.runs[mid].lenMinus1;
            if (x < s) hi = mid;
            else if (x > e) lo = mid + 1;
            else return true;
        }
        return false;
    }
}

/* SIMD128 bitset union / intersect / difference */
Container bitsetOr(const ref Container a, const ref Container b) @nogc nothrow {
    Container outC = makeBitsetContainer();
    const(ulong2)* va = cast(const(ulong2)*)a.bits;
    const(ulong2)* vb = cast(const(ulong2)*)b.bits;
    ulong2* vo = cast(ulong2*)outC.bits;
    for (size_t i = 0; i < BITSET_WORDS / 2; i++) {
        vo[i] = va[i] | vb[i];
    }
    outC.cardinality = simdPopcount1024(outC.bits, BITSET_WORDS);
    return runOptimize(outC);
}

Container bitsetAnd(const ref Container a, const ref Container b) @nogc nothrow {
    Container outC = makeBitsetContainer();
    const(ulong2)* va = cast(const(ulong2)*)a.bits;
    const(ulong2)* vb = cast(const(ulong2)*)b.bits;
    ulong2* vo = cast(ulong2*)outC.bits;
    for (size_t i = 0; i < BITSET_WORDS / 2; i++) {
        vo[i] = va[i] & vb[i];
    }
    outC.cardinality = simdPopcount1024(outC.bits, BITSET_WORDS);
    return runOptimize(outC);
}

Container bitsetAndNot(const ref Container a, const ref Container b) @nogc nothrow {
    Container outC = makeBitsetContainer();
    const(ulong2)* va = cast(const(ulong2)*)a.bits;
    const(ulong2)* vb = cast(const(ulong2)*)b.bits;
    ulong2* vo = cast(ulong2*)outC.bits;
    for (size_t i = 0; i < BITSET_WORDS / 2; i++) {
        vo[i] = va[i] & ~vb[i];
    }
    outC.cardinality = simdPopcount1024(outC.bits, BITSET_WORDS);
    return runOptimize(outC);
}

Container toBitsetView(const ref Container c) @nogc nothrow {
    if (c.kind == KIND_BITSET) return cloneContainer(c);
    if (c.kind == KIND_ARRAY) return arrayToBitset(c);
    return runToBitset(c);
}

Container containerUnion(const ref Container a, const ref Container b) @nogc nothrow {
    if (a.kind == KIND_ARRAY && b.kind == KIND_ARRAY) {
        Container outC = makeArrayContainer(ARRAY_MAX_CARD);
        uint i = 0, j = 0, k = 0;
        while (i < a.length && j < b.length) {
            ushort va = a.arr[i], vb = b.arr[j];
            if (k >= ARRAY_MAX_CARD) break;
            if (va < vb) { outC.arr[k++] = va; i++; }
            else if (vb < va) { outC.arr[k++] = vb; j++; }
            else { outC.arr[k++] = va; i++; j++; }
        }
        if (i < a.length && j < b.length && k >= ARRAY_MAX_CARD) {
            Container ba = arrayToBitset(a);
            Container bb = arrayToBitset(b);
            return bitsetOr(ba, bb);
        }
        while (i < a.length) {
            if (k >= ARRAY_MAX_CARD) {
                Container ba = arrayToBitset(a);
                Container bb = arrayToBitset(b);
                return bitsetOr(ba, bb);
            }
            outC.arr[k++] = a.arr[i++];
        }
        while (j < b.length) {
            if (k >= ARRAY_MAX_CARD) {
                Container ba = arrayToBitset(a);
                Container bb = arrayToBitset(b);
                return bitsetOr(ba, bb);
            }
            outC.arr[k++] = b.arr[j++];
        }
        outC.length = k;
        outC.cardinality = k;
        return runOptimize(outC);
    }
    Container ba = toBitsetView(a);
    Container bb = toBitsetView(b);
    return bitsetOr(ba, bb);
}

Container containerIntersect(const ref Container a, const ref Container b) @nogc nothrow {
    if (a.kind == KIND_ARRAY && b.kind == KIND_ARRAY) {
        Container outC = makeArrayContainer(ARRAY_MAX_CARD);
        uint i = 0, j = 0, k = 0;
        while (i < a.length && j < b.length) {
            ushort va = a.arr[i], vb = b.arr[j];
            if (va < vb) i++;
            else if (vb < va) j++;
            else { outC.arr[k++] = va; i++; j++; }
        }
        outC.length = k;
        outC.cardinality = k;
        return runOptimize(outC);
    }
    Container ba = toBitsetView(a);
    Container bb = toBitsetView(b);
    return bitsetAnd(ba, bb);
}

Container containerDifference(const ref Container a, const ref Container b) @nogc nothrow {
    if (a.kind == KIND_ARRAY && b.kind == KIND_ARRAY) {
        Container outC = makeArrayContainer(ARRAY_MAX_CARD);
        uint i = 0, j = 0, k = 0;
        while (i < a.length && j < b.length) {
            ushort va = a.arr[i], vb = b.arr[j];
            if (va < vb) { outC.arr[k++] = va; i++; }
            else if (vb < va) { j++; }
            else { i++; j++; }
        }
        while (i < a.length) outC.arr[k++] = a.arr[i++];
        outC.length = k;
        outC.cardinality = k;
        return runOptimize(outC);
    }
    Container ba = toBitsetView(a);
    Container bb = toBitsetView(b);
    return bitsetAndNot(ba, bb);
}

/* Serialize container to Roaring format bytes and return byte count */
uint serializeContainer(const ref Container c, ubyte* dst) @nogc nothrow {
    if (c.kind == KIND_ARRAY) {
        dst[0] = KIND_ARRAY;
        dst[1] = cast(ubyte)(c.length & 0xFF);
        dst[2] = cast(ubyte)(c.length >> 8);
        memcpy(dst + 3, c.arr, c.length * 2);
        return 3 + c.length * 2;
    } else if (c.kind == KIND_BITSET) {
        dst[0] = KIND_BITSET;
        memcpy(dst + 1, c.bits, BITSET_WORDS * 8);
        return 1 + BITSET_WORDS * 8;
    } else {
        dst[0] = KIND_RUN;
        dst[1] = cast(ubyte)(c.length & 0xFF);
        dst[2] = cast(ubyte)(c.length >> 8);
        memcpy(dst + 3, c.runs, c.length * 4);
        return 3 + c.length * 4;
    }
}

Container deserializeContainer(const(ubyte)* src, uint* consumed) @nogc nothrow {
    ubyte kind = src[0];
    if (kind == KIND_ARRAY) {
        uint len = src[1] | (cast(uint)src[2] << 8);
        Container c = makeArrayContainer(ARRAY_MAX_CARD);
        c.length = len;
        c.cardinality = len;
        memcpy(c.arr, src + 3, len * 2);
        *consumed = 3 + len * 2;
        return c;
    } else if (kind == KIND_BITSET) {
        Container c = makeBitsetContainer();
        memcpy(c.bits, src + 1, BITSET_WORDS * 8);
        c.cardinality = simdPopcount1024(c.bits, BITSET_WORDS);
        *consumed = 1 + BITSET_WORDS * 8;
        return c;
    } else {
        uint len = src[1] | (cast(uint)src[2] << 8);
        Container c = makeRunContainer(RUN_MAX_RUNS);
        c.length = len;
        memcpy(c.runs, src + 3, len * 4);
        uint card = 0;
        for (uint i = 0; i < len; i++) {
            card += cast(uint)c.runs[i].lenMinus1 + 1;
        }
        c.cardinality = card;
        *consumed = 3 + len * 4;
        return c;
    }
}
