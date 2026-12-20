module main;

import louds;

ulong fnv64(ulong h, ulong v) @nogc nothrow {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

uint xorshift32(ref uint s) @nogc nothrow {
    uint x = s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    s = x;
    return x;
}

void writeStr(ubyte* dst, ref uint pos, const(char)* s) @nogc nothrow {
    while (*s != 0) {
        dst[pos++] = cast(ubyte)(*s);
        s++;
    }
}

void writeUInt2(ubyte* dst, ref uint pos, uint v) @nogc nothrow {
    dst[pos++] = cast(ubyte)('0' + ((v / 10) % 10));
    dst[pos++] = cast(ubyte)('0' + (v % 10));
}

int cmpKey(const ref KeyEntry a, const ref KeyEntry b) @nogc nothrow {
    uint minLen = (a.len < b.len) ? a.len : b.len;
    for (uint i = 0; i < minLen; i++) {
        if (a.ptr[i] < b.ptr[i]) return -1;
        if (a.ptr[i] > b.ptr[i]) return 1;
    }
    if (a.len < b.len) return -1;
    if (a.len > b.len) return 1;
    return 0;
}

void sortKeys(KeyEntry* keys, uint n) @nogc nothrow {
    for (uint i = 1; i < n; i++) {
        KeyEntry cur = keys[i];
        int j = cast(int)i - 1;
        while (j >= 0 && cmpKey(keys[j], cur) > 0) {
            keys[j + 1] = keys[j];
            j--;
        }
        keys[j + 1] = cur;
    }
}

extern(C) ulong benchmark() @nogc nothrow {
    glorp_heap_reset();

    static immutable char*[6] roots = [
        "/api/v1/auth/",
        "/api/v1/users/",
        "/api/v2/index/",
        "/pkg/std/algo/",
        "/pkg/wasm/simd/",
        "/sys/kernel/mm/"
    ];
    static immutable char*[6] mids = [
        "alpha/", "beta/", "core/", "delta/", "edge/", "fast/"
    ];
    static immutable char*[6] leaves = [
        "build", "compact", "lookup", "query", "rank", "select"
    ];

    enum uint NUM_KEYS = 640;
    ubyte* arena = cast(ubyte*)glorp_malloc(NUM_KEYS * 64);
    KeyEntry* keys = cast(KeyEntry*)glorp_malloc(NUM_KEYS * KeyEntry.sizeof);
    uint arenaOff = 0;
    uint rng = 0x5A17BEEFU;

    for (uint i = 0; i < NUM_KEYS; i++) {
        uint start = arenaOff;
        uint r = i % 6;
        uint m = (i / 6) % 6;
        uint l = (i / 36) % 6;
        uint shard = i / 216;
        writeStr(arena, arenaOff, roots[r]);
        writeStr(arena, arenaOff, mids[m]);
        writeStr(arena, arenaOff, leaves[l]);
        arena[arenaOff++] = '_';
        writeUInt2(arena, arenaOff, shard);
        arena[arenaOff++] = '_';
        writeUInt2(arena, arenaOff, i % 97);
        // Append deterministic branch suffix on half the keys to test non-leaf terminals
        if ((i & 1) == 0) {
            uint rv = xorshift32(rng);
            arena[arenaOff++] = '.';
            arena[arenaOff++] = cast(ubyte)('a' + (rv % 26));
            arena[arenaOff++] = cast(ubyte)('a' + ((rv >> 5) % 26));
        }
        keys[i] = KeyEntry(arena + start, arenaOff - start, 1000 + i * 7);
    }

    sortKeys(keys, NUM_KEYS);

    // Deduplicate sorted keys
    uint uniq = 0;
    for (uint i = 0; i < NUM_KEYS; i++) {
        if (uniq == 0 || cmpKey(keys[uniq - 1], keys[i]) != 0) {
            keys[uniq++] = keys[i];
        }
    }

    LoudsTrie trie = buildLoudsTrie(keys, uniq);

    ulong h = 14695981039346656037UL;
    h = fnv64(h, trie.numNodes);
    h = fnv64(h, trie.numTerminals);
    h = fnv64(h, trie.louds.numBits);

    // 1. Positive lookups + parent-chain key reconstruction check
    ubyte[128] reconBuf;
    for (uint i = 0; i < uniq; i++) {
        uint nodeId = 0;
        uint got = lookupKey(trie, keys[i].ptr, keys[i].len, nodeId);
        if (got != keys[i].valueId) {
            return 0xDEAD0001UL | i;
        }
        h = fnv64(h, got);
        h = fnv64(h, nodeId);

        if ((i & 3) == 0) {
            uint rlen = reconstructKey(trie, nodeId, reconBuf.ptr, 128);
            if (rlen != keys[i].len) return 0xDEAD0002UL | i;
            for (uint j = 0; j < rlen; j++) {
                if (reconBuf[j] != keys[i].ptr[j]) return 0xDEAD0003UL | i;
            }
        }
    }

    // 2. Negative lookups (truncated prefixes & mutated keys)
    ubyte[64] negBuf;
    for (uint i = 0; i < 128; i++) {
        uint kIdx = (i * 5) % uniq;
        uint nlen = keys[kIdx].len;
        if (nlen > 64) nlen = 64;
        for (uint j = 0; j < nlen; j++) negBuf[j] = keys[kIdx].ptr[j];
        // Mutate last byte to '~' (not in key alphabet)
        negBuf[nlen - 1] = '~';
        uint dummyNode = 0;
        if (lookupKey(trie, negBuf.ptr, nlen, dummyNode) != NOT_FOUND) {
            return 0xDEAD0004UL | i;
        }
        // Truncate to mid-label prefix (never a terminal)
        if (nlen > 6) {
            if (lookupKey(trie, negBuf.ptr, 5, dummyNode) != NOT_FOUND) {
                return 0xDEAD0005UL | i;
            }
        }
    }

    // 3. Prefix subtree enumeration across root and mid-level prefixes
    for (uint r = 0; r < 6; r++) {
        uint plen = 0;
        writeStr(negBuf.ptr, plen, roots[r]);
        uint cnt = countPrefixSubtree(trie, negBuf.ptr, plen, h);
        h = fnv64(h, cnt);
    }

    return h;
}
