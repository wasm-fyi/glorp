module main;

import types;
import extsort;
import merge_join;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}

private __gshared Tuple[REL_CAP] gLeftInput;
private __gshared Tuple[REL_CAP] gRightInput;
private __gshared RelationRuns gLeftRuns;
private __gshared RelationRuns gRightRuns;
private __gshared KWayMerger gLeftMerger;
private __gshared KWayMerger gRightMerger;
private __gshared MarkRestoreCursor gCursor;

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private void generateSkewedRelation(Tuple* dst, uint count, ulong seed, uint idBase, int keyBias) {
    ulong rng = seed;
    for (uint i = 0; i < count; i++) {
        ulong r = splitmix64(&rng);
        int key;
        // 30% hot skewed keys (creating N:M duplicate groups), 70% spread keys
        if ((r % 10) < 3) {
            key = keyBias + cast(int)((r >> 8) % 29) * 3;
        } else {
            key = keyBias + cast(int)((r >> 16) % 1200);
        }
        dst[i] = Tuple(
            idBase + i,
            key,
            cast(int)((r >> 32) % 2000) - 1000,
            cast(uint)((r >> 48) & 0xFFFF)
        );
    }
}

private ulong verifySmallReference() {
    enum uint N = 96;

    generateSkewedRelation(&gLeftInput[0], N, 0x1111222233334444UL, 1, 0);
    generateSkewedRelation(&gRightInput[0], N, 0x5555666677778888UL, 1000, 0);

    // Brute-force reference equijoin count and sum
    ulong refCount = 0;
    long refSum = 0;
    for (uint i = 0; i < N; i++) {
        for (uint j = 0; j < N; j++) {
            if (gLeftInput[i].key == gRightInput[j].key) {
                refCount++;
                refSum += cast(long)gLeftInput[i].payload + cast(long)gRightInput[j].payload;
            }
        }
    }

    sortIntoRuns(&gLeftInput[0], N, &gLeftRuns);
    sortIntoRuns(&gRightInput[0], N, &gRightRuns);
    gLeftMerger.setup(&gLeftRuns);
    gRightMerger.setup(&gRightRuns);
    JoinStats st = executeSortMergeJoin(&gLeftMerger, &gRightMerger, &gCursor);
    if (st.matchCount != refCount || st.payloadSum != refSum) {
        return 0;
    }
    return st.pairHash;
}

ulong benchmark() {
    ulong refHash = verifySmallReference();
    if (refHash == 0) return 0xDEAD000100000001UL;

    generateSkewedRelation(&gLeftInput[0], REL_CAP, 0xA1B2C3D4E5F60718UL, 1, -200);
    generateSkewedRelation(&gRightInput[0], REL_CAP, 0x9988776655443322UL, 100001, -150);

    sortIntoRuns(&gLeftInput[0], REL_CAP, &gLeftRuns);
    sortIntoRuns(&gRightInput[0], REL_CAP, &gRightRuns);

    gLeftMerger.setup(&gLeftRuns);
    gRightMerger.setup(&gRightRuns);

    JoinStats st = executeSortMergeJoin(&gLeftMerger, &gRightMerger, &gCursor);

    ulong digest = 0xcbf29ce484222325UL ^ refHash;
    digest = (digest ^ st.matchCount) * 0x100000001b3UL;
    digest = (digest ^ cast(ulong)st.payloadSum) * 0x100000001b3UL;
    digest = (digest ^ st.pairHash) * 0x100000001b3UL;
    digest = (digest ^ st.backtracks) * 0x100000001b3UL;
    digest = (digest ^ st.restoreSteps) * 0x100000001b3UL;
    return digest;
}
