module repair;

import types;

private enum int HASH_CAP = 65536;
private enum int HASH_MASK = HASH_CAP - 1;
private enum int MAX_FREQ_BUCKET = 512;

private struct Digram {
    ulong key;
    int occHead;
    int count;
    int freqPrev;
    int freqNext;
    int hashNext;
    uint _pad;
}

private struct RePairState {
    int* sym;
    int* prev;
    int* next;
    int* occPrev;
    int* occNext;
    int* occEntry;
    int seqLen;

    Digram* digrams;
    int numDigrams;
    int capDigrams;
    int* hashHeads;
    int[MAX_FREQ_BUCKET + 1] freqHeads;
    int maxFreqHint;
}

pragma(inline, true)
private ulong makePairKey(int a, int b) {
    return (cast(ulong)cast(uint)a << 32) | cast(ulong)cast(uint)b;
}

pragma(inline, true)
private uint hashPairKey(ulong key) {
    ulong x = key * 0x9E3779B97F4A7C15UL;
    return cast(uint)((x ^ (x >> 32)) & HASH_MASK);
}

private void freqUnlink(RePairState* st, int d) {
    int c = st.digrams[d].count;
    if (c < 2) return;
    int bkt = c <= MAX_FREQ_BUCKET ? c : MAX_FREQ_BUCKET;
    int pv = st.digrams[d].freqPrev;
    int nx = st.digrams[d].freqNext;
    if (pv >= 0) {
        st.digrams[pv].freqNext = nx;
    } else if (st.freqHeads[bkt] == d) {
        st.freqHeads[bkt] = nx;
    }
    if (nx >= 0) {
        st.digrams[nx].freqPrev = pv;
    }
    st.digrams[d].freqPrev = -1;
    st.digrams[d].freqNext = -1;
}

private void freqLink(RePairState* st, int d) {
    int c = st.digrams[d].count;
    if (c < 2) return;
    int bkt = c <= MAX_FREQ_BUCKET ? c : MAX_FREQ_BUCKET;
    int oldHead = st.freqHeads[bkt];
    st.digrams[d].freqPrev = -1;
    st.digrams[d].freqNext = oldHead;
    if (oldHead >= 0) {
        st.digrams[oldHead].freqPrev = d;
    }
    st.freqHeads[bkt] = d;
    if (bkt > st.maxFreqHint) {
        st.maxFreqHint = bkt;
    }
}

private int findOrCreateDigram(RePairState* st, ulong key) {
    uint h = hashPairKey(key);
    int cur = st.hashHeads[h];
    while (cur >= 0) {
        if (st.digrams[cur].key == key) return cur;
        cur = st.digrams[cur].hashNext;
    }
    if (st.numDigrams >= st.capDigrams) {
        return -1;
    }
    int id = st.numDigrams++;
    st.digrams[id].key = key;
    st.digrams[id].occHead = -1;
    st.digrams[id].count = 0;
    st.digrams[id].freqPrev = -1;
    st.digrams[id].freqNext = -1;
    st.digrams[id].hashNext = st.hashHeads[h];
    st.hashHeads[h] = id;
    return id;
}

private void removeOcc(RePairState* st, int pos) {
    if (pos < 0) return;
    int d = st.occEntry[pos];
    if (d < 0) return;

    int pv = st.occPrev[pos];
    int nx = st.occNext[pos];
    if (pv >= 0) {
        st.occNext[pv] = nx;
    } else {
        st.digrams[d].occHead = nx;
    }
    if (nx >= 0) {
        st.occPrev[nx] = pv;
    }
    st.occPrev[pos] = -1;
    st.occNext[pos] = -1;
    st.occEntry[pos] = -1;

    freqUnlink(st, d);
    st.digrams[d].count--;
    freqLink(st, d);
}

private void addOcc(RePairState* st, int pos) {
    if (pos < 0) return;
    int nxPos = st.next[pos];
    if (nxPos < 0) return;
    int a = st.sym[pos];
    int b = st.sym[nxPos];
    if (a < 0 || b < 0) return;

    int d = findOrCreateDigram(st, makePairKey(a, b));
    if (d < 0) return;

    int oldHead = st.digrams[d].occHead;
    st.occPrev[pos] = -1;
    st.occNext[pos] = oldHead;
    if (oldHead >= 0) {
        st.occPrev[oldHead] = pos;
    }
    st.digrams[d].occHead = pos;
    st.occEntry[pos] = d;

    freqUnlink(st, d);
    st.digrams[d].count++;
    freqLink(st, d);
}

private int popBestDigram(RePairState* st) {
    while (st.maxFreqHint >= 2) {
        int d = st.freqHeads[st.maxFreqHint];
        if (d >= 0) {
            if (st.maxFreqHint == MAX_FREQ_BUCKET) {
                // Scan overflow bucket for highest count
                int best = d;
                int bestCnt = st.digrams[d].count;
                int cur = st.digrams[d].freqNext;
                int steps = 0;
                while (cur >= 0 && steps < 64) {
                    if (st.digrams[cur].count > bestCnt) {
                        bestCnt = st.digrams[cur].count;
                        best = cur;
                    }
                    cur = st.digrams[cur].freqNext;
                    steps++;
                }
                return best;
            }
            return d;
        }
        st.maxFreqHint--;
    }
    return -1;
}

private int addRule(SLPGrammar* g, int left, int right) {
    if (g.numRules >= g.capacity) return -1;
    int id = g.numRules++;
    SLPRule* r = &g.rules[id];
    r.left = left;
    r.right = right;
    r.len = g.rules[left].len + g.rules[right].len;
    uint hl = g.rules[left].height;
    uint hr = g.rules[right].height;
    r.height = 1 + (hl > hr ? hl : hr);
    r.hash32 = (g.rules[left].hash32 * 16777619u) ^ g.rules[right].hash32 ^ cast(uint)id;
    r.countA = g.rules[left].countA + g.rules[right].countA;
    return id;
}

private int buildBalancedRoot(SLPGrammar* g, int* syms, int count) {
    if (count <= 0) return 0;
    if (count == 1) return syms[0];
    int mid = count / 2;
    int l = buildBalancedRoot(g, syms, mid);
    int r = buildBalancedRoot(g, syms + mid, count - mid);
    return addRule(g, l, r);
}

SLPGrammar* repairCompress(const(ubyte)* data, size_t nBytes, int maxRules) {
    int n = cast(int)nBytes;
    SLPGrammar* g = cast(SLPGrammar*)glorp_calloc(1, SLPGrammar.sizeof);
    g.capacity = maxRules;
    g.rules = cast(SLPRule*)glorp_calloc(cast(size_t)maxRules, SLPRule.sizeof);
    g.numRules = 256;
    for (int c = 0; c < 256; c++) {
        g.rules[c].left = -1;
        g.rules[c].right = -1;
        g.rules[c].len = 1;
        g.rules[c].height = 0;
        g.rules[c].hash32 = 2166136261u ^ cast(uint)c;
        g.rules[c].countA = (c == '{') ? 1UL : 0UL;
    }

    RePairState st;
    st.seqLen = n;
    st.sym      = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    st.prev     = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    st.next     = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    st.occPrev  = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    st.occNext  = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    st.occEntry = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);

    st.capDigrams = 65536;
    st.numDigrams = 0;
    st.digrams = cast(Digram*)glorp_malloc(cast(size_t)st.capDigrams * Digram.sizeof);
    st.hashHeads = cast(int*)glorp_malloc(HASH_CAP * int.sizeof);
    for (int i = 0; i < HASH_CAP; i++) st.hashHeads[i] = -1;
    for (int i = 0; i <= MAX_FREQ_BUCKET; i++) st.freqHeads[i] = -1;
    st.maxFreqHint = 0;

    for (int i = 0; i < n; i++) {
        st.sym[i] = cast(int)data[i];
        st.prev[i] = i - 1;
        st.next[i] = (i + 1 < n) ? (i + 1) : -1;
        st.occPrev[i] = -1;
        st.occNext[i] = -1;
        st.occEntry[i] = -1;
    }

    for (int i = 0; i + 1 < n; i++) {
        addOcc(&st, i);
    }

    while (g.numRules + 2 < g.capacity && st.numDigrams + 4 < st.capDigrams) {
        int d = popBestDigram(&st);
        if (d < 0) break;
        int freq = st.digrams[d].count;
        if (freq < 2) break;

        ulong dkey = st.digrams[d].key;
        int a = cast(int)(dkey >> 32);
        int b = cast(int)(dkey & 0xFFFFFFFFUL);
        int newSym = addRule(g, a, b);
        if (newSym < 0) break;

        while (st.digrams[d].occHead >= 0) {
            int p = st.digrams[d].occHead;
            int q = st.next[p];
            if (q < 0 || st.sym[p] != a || st.sym[q] != b) {
                removeOcc(&st, p);
                continue;
            }
            int leftPos = st.prev[p];
            int rightPos = st.next[q];

            removeOcc(&st, leftPos);
            removeOcc(&st, p);
            removeOcc(&st, q);

            st.sym[p] = newSym;
            st.sym[q] = -1;
            st.next[p] = rightPos;
            if (rightPos >= 0) {
                st.prev[rightPos] = p;
            }
            st.prev[q] = -1;
            st.next[q] = -1;

            addOcc(&st, leftPos);
            addOcc(&st, p);
        }
    }

    // Gather remaining reduced sequence symbols
    int* remSyms = cast(int*)glorp_malloc(cast(size_t)n * int.sizeof);
    int rcnt = 0;
    int cur = 0;
    while (cur < n && st.sym[cur] < 0) cur++;
    while (cur >= 0) {
        remSyms[rcnt++] = st.sym[cur];
        cur = st.next[cur];
    }
    g.reducedCount = rcnt;
    g.rootSym = buildBalancedRoot(g, remSyms, rcnt);

    glorp_free(remSyms);
    glorp_free(st.hashHeads);
    glorp_free(st.digrams);
    glorp_free(st.occEntry);
    glorp_free(st.occNext);
    glorp_free(st.occPrev);
    glorp_free(st.next);
    glorp_free(st.prev);
    glorp_free(st.sym);
    return g;
}
