module lct;

import core.simd;
import ldc.simd;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

enum uint MAX_LCT_NODES = 8192;

// SIMD128 4-lane aggregate: [size, sum, maxVal, xorHash]
struct LctNode {
    uint[2] ch;
    uint p;
    ubyte rev;
    uint val;
    uint maxId;
    uint4 agg; // [0]=size, [1]=sum, [2]=maxVal, [3]=xorHash
}

__gshared LctNode[MAX_LCT_NODES] g_nodes;
__gshared uint[MAX_LCT_NODES] g_stack;

void lctInit(uint count) @nogc nothrow {
    memset(g_nodes.ptr, 0, (count + 1) * LctNode.sizeof);
    for (uint i = 1; i <= count; i++) {
        g_nodes[i].maxId = i;
        g_nodes[i].agg = [1, 0, 0, 0];
    }
}

void lctSetVal(uint x, uint v) @nogc nothrow {
    g_nodes[x].val = v;
    g_nodes[x].maxId = x;
    uint4 a = v;
    a[0] = 1;
    g_nodes[x].agg = a;
}

pragma(inline, true)
bool isAuxRoot(uint x) @nogc nothrow {
    uint p = g_nodes[x].p;
    return p == 0 || (g_nodes[p].ch[0] != x && g_nodes[p].ch[1] != x);
}

pragma(inline, true)
void toggleRev(uint x) @nogc nothrow {
    if (x == 0) return;
    uint tmp = g_nodes[x].ch[0];
    g_nodes[x].ch[0] = g_nodes[x].ch[1];
    g_nodes[x].ch[1] = tmp;
    g_nodes[x].rev ^= 1;
}

pragma(inline, true)
void push(uint x) @nogc nothrow {
    if (g_nodes[x].rev != 0) {
        toggleRev(g_nodes[x].ch[0]);
        toggleRev(g_nodes[x].ch[1]);
        g_nodes[x].rev = 0;
    }
}

pragma(inline, true)
void pull(uint x) @nogc nothrow {
    uint l = g_nodes[x].ch[0];
    uint r = g_nodes[x].ch[1];

    uint v = g_nodes[x].val;
    uint4 acc = v;
    acc[0] = 1;
    uint bestVal = v;
    uint bestId = x;

    if (l != 0) {
        uint4 la = g_nodes[l].agg;
        uint4 sumXor = acc + la;
        acc[0] = sumXor[0];
        acc[1] = sumXor[1];
        acc[3] = acc[3] ^ la[3];
        if (la[2] > bestVal) {
            bestVal = la[2];
            bestId = g_nodes[l].maxId;
        }
    }
    if (r != 0) {
        uint4 ra = g_nodes[r].agg;
        uint4 sumXor = acc + ra;
        acc[0] = sumXor[0];
        acc[1] = sumXor[1];
        acc[3] = acc[3] ^ ra[3];
        if (ra[2] > bestVal) {
            bestVal = ra[2];
            bestId = g_nodes[r].maxId;
        }
    }
    acc[2] = bestVal;
    g_nodes[x].agg = acc;
    g_nodes[x].maxId = bestId;
}

void rotate(uint x) @nogc nothrow {
    uint y = g_nodes[x].p;
    uint z = g_nodes[y].p;
    uint k = (g_nodes[y].ch[1] == x) ? 1 : 0;

    if (!isAuxRoot(y)) {
        g_nodes[z].ch[g_nodes[z].ch[1] == y ? 1 : 0] = x;
    }
    g_nodes[x].p = z;

    uint b = g_nodes[x].ch[k ^ 1];
    g_nodes[y].ch[k] = b;
    if (b != 0) g_nodes[b].p = y;

    g_nodes[x].ch[k ^ 1] = y;
    g_nodes[y].p = x;

    pull(y);
    pull(x);
}

void splay(uint x) @nogc nothrow {
    uint sp = 0;
    uint cur = x;
    g_stack[sp++] = cur;
    while (!isAuxRoot(cur)) {
        cur = g_nodes[cur].p;
        g_stack[sp++] = cur;
    }
    while (sp > 0) {
        push(g_stack[--sp]);
    }

    while (!isAuxRoot(x)) {
        uint y = g_nodes[x].p;
        uint z = g_nodes[y].p;
        if (!isAuxRoot(y)) {
            bool zigzig = ((g_nodes[y].ch[0] == x) == (g_nodes[z].ch[0] == y));
            rotate(zigzig ? y : x);
        }
        rotate(x);
    }
}

uint access(uint x) @nogc nothrow {
    uint last = 0;
    for (uint y = x; y != 0; y = g_nodes[y].p) {
        splay(y);
        g_nodes[y].ch[1] = last;
        pull(y);
        last = y;
    }
    splay(x);
    return last;
}

void makeRoot(uint x) @nogc nothrow {
    access(x);
    toggleRev(x);
}

uint findRoot(uint x) @nogc nothrow {
    access(x);
    while (true) {
        push(x);
        if (g_nodes[x].ch[0] == 0) break;
        x = g_nodes[x].ch[0];
    }
    splay(x);
    return x;
}

bool connected(uint x, uint y) @nogc nothrow {
    if (x == y) return true;
    makeRoot(x);
    return findRoot(y) == x;
}

bool linkNodes(uint x, uint y) @nogc nothrow {
    if (x == y) return false;
    makeRoot(x);
    if (findRoot(y) == x) return false;
    g_nodes[x].p = y;
    return true;
}

bool cutNodes(uint x, uint y) @nogc nothrow {
    makeRoot(x);
    if (findRoot(y) != x || g_nodes[y].p != x || g_nodes[y].ch[0] != 0) {
        return false;
    }
    g_nodes[y].p = 0;
    g_nodes[x].ch[1] = 0;
    pull(x);
    return true;
}

void updateNode(uint x, uint newVal) @nogc nothrow {
    access(x);
    g_nodes[x].val = newVal;
    pull(x);
}

// Query path (x .. y): returns agg [len, sum, maxVal, xorHash] and outMaxId
uint4 queryPath(uint x, uint y, out uint outMaxId) @nogc nothrow {
    makeRoot(x);
    access(y);
    outMaxId = g_nodes[y].maxId;
    return g_nodes[y].agg;
}

// SIMD128 batch check: count how many of `n` nodes have agg[2] >= threshold
uint simdCountHighMax(const(uint)* nodeIds, uint n, uint threshold) @nogc nothrow {
    uint4 threshVec = threshold;
    uint[4] buf;
    uint hits = 0;
    uint i = 0;
    for (; i + 4 <= n; i += 4) {
        buf[0] = g_nodes[nodeIds[i + 0]].agg[2];
        buf[1] = g_nodes[nodeIds[i + 1]].agg[2];
        buf[2] = g_nodes[nodeIds[i + 2]].agg[2];
        buf[3] = g_nodes[nodeIds[i + 3]].agg[2];
        uint4 v = loadUnaligned!uint4(buf.ptr);
        int4 ge = greaterOrEqualMask!uint4(v, threshVec);
        for (int k = 0; k < 4; k++) {
            if (ge[k] != 0) hits++;
        }
    }
    for (; i < n; i++) {
        if (g_nodes[nodeIds[i]].agg[2] >= threshold) hits++;
    }
    return hits;
}
