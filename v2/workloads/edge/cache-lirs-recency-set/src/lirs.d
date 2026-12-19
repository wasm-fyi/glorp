module lirs;

@nogc nothrow:

enum uint CAP_TOTAL = 512;
enum uint CAP_HIR   = 32;
enum uint CAP_LIR   = CAP_TOTAL - CAP_HIR;
enum uint MAX_NODES = 2048;
enum uint MAX_S_LEN = 1800;
enum uint HASH_CAP  = 4096;
enum uint HASH_MASK = HASH_CAP - 1;

enum ubyte ST_FREE       = 0;
enum ubyte ST_LIR        = 1;
enum ubyte ST_HIR_RES    = 2;
enum ubyte ST_HIR_NONRES = 3;

enum int HT_EMPTY = -1;
enum int HT_TOMB  = -2;

struct LirsNode {
    uint key;
    int sPrev;
    int sNext;
    int qPrev;
    int qNext;
    int freeNext;
    ubyte status;
    ubyte inS;
    ubyte inQ;
    ubyte pad;
}

struct LirsCache {
    LirsNode[MAX_NODES] nodes;
    int[HASH_CAP] table;
    int freeHead;
    int sHead;
    int sTail;
    int qHead;
    int qTail;
    uint sLen;
    uint lirCount;
    uint hirResCount;
    ulong accesses;
    ulong hits;
    ulong nonResHits;
    ulong promotions;
    ulong demotions;
    ulong evictions;
}

pragma(inline, true)
uint hashU32(uint k) {
    uint x = k;
    x ^= x >> 16;
    x *= 0x7FEB352Du;
    x ^= x >> 15;
    x *= 0x846CA68Bu;
    x ^= x >> 16;
    return x;
}

void lirsInit(LirsCache* c) {
    c.table[] = HT_EMPTY;
    foreach (i; 0 .. MAX_NODES) {
        c.nodes[i].key = 0;
        c.nodes[i].sPrev = -1;
        c.nodes[i].sNext = -1;
        c.nodes[i].qPrev = -1;
        c.nodes[i].qNext = -1;
        c.nodes[i].freeNext = (i + 1 < MAX_NODES) ? cast(int)(i + 1) : -1;
        c.nodes[i].status = ST_FREE;
        c.nodes[i].inS = 0;
        c.nodes[i].inQ = 0;
        c.nodes[i].pad = 0;
    }
    c.freeHead = 0;
    c.sHead = -1;
    c.sTail = -1;
    c.qHead = -1;
    c.qTail = -1;
    c.sLen = 0;
    c.lirCount = 0;
    c.hirResCount = 0;
    c.accesses = 0;
    c.hits = 0;
    c.nonResHits = 0;
    c.promotions = 0;
    c.demotions = 0;
    c.evictions = 0;
}

int htFind(const(LirsCache)* c, uint key) {
    uint idx = hashU32(key) & HASH_MASK;
    foreach (_; 0 .. HASH_CAP) {
        int v = c.table[idx];
        if (v == HT_EMPTY) return -1;
        if (v >= 0 && c.nodes[v].key == key) return v;
        idx = (idx + 1u) & HASH_MASK;
    }
    return -1;
}

void htInsert(LirsCache* c, uint key, int nodeIdx) {
    uint idx = hashU32(key) & HASH_MASK;
    int firstTomb = -1;
    foreach (_; 0 .. HASH_CAP) {
        int v = c.table[idx];
        if (v == HT_EMPTY) {
            uint dst = (firstTomb >= 0) ? cast(uint)firstTomb : idx;
            c.table[dst] = nodeIdx;
            return;
        }
        if (v == HT_TOMB && firstTomb < 0) {
            firstTomb = cast(int)idx;
        } else if (v >= 0 && c.nodes[v].key == key) {
            c.table[idx] = nodeIdx;
            return;
        }
        idx = (idx + 1u) & HASH_MASK;
    }
    if (firstTomb >= 0) {
        c.table[firstTomb] = nodeIdx;
    }
}

void htRemove(LirsCache* c, uint key) {
    uint idx = hashU32(key) & HASH_MASK;
    foreach (_; 0 .. HASH_CAP) {
        int v = c.table[idx];
        if (v == HT_EMPTY) return;
        if (v >= 0 && c.nodes[v].key == key) {
            c.table[idx] = HT_TOMB;
            return;
        }
        idx = (idx + 1u) & HASH_MASK;
    }
}

int allocNode(LirsCache* c) {
    int idx = c.freeHead;
    if (idx < 0) return -1;
    c.freeHead = c.nodes[idx].freeNext;
    c.nodes[idx].freeNext = -1;
    return idx;
}

void freeNode(LirsCache* c, int idx) {
    c.nodes[idx].status = ST_FREE;
    c.nodes[idx].inS = 0;
    c.nodes[idx].inQ = 0;
    c.nodes[idx].sPrev = -1;
    c.nodes[idx].sNext = -1;
    c.nodes[idx].qPrev = -1;
    c.nodes[idx].qNext = -1;
    c.nodes[idx].freeNext = c.freeHead;
    c.freeHead = idx;
}

void sRemove(LirsCache* c, int idx) {
    if (!c.nodes[idx].inS) return;
    int p = c.nodes[idx].sPrev;
    int n = c.nodes[idx].sNext;
    if (p >= 0) c.nodes[p].sNext = n;
    else c.sHead = n;
    if (n >= 0) c.nodes[n].sPrev = p;
    else c.sTail = p;
    c.nodes[idx].sPrev = -1;
    c.nodes[idx].sNext = -1;
    c.nodes[idx].inS = 0;
    if (c.sLen > 0) c.sLen--;
}

void sPushTop(LirsCache* c, int idx) {
    if (c.nodes[idx].inS) sRemove(c, idx);
    c.nodes[idx].sPrev = -1;
    c.nodes[idx].sNext = c.sHead;
    if (c.sHead >= 0) c.nodes[c.sHead].sPrev = idx;
    c.sHead = idx;
    if (c.sTail < 0) c.sTail = idx;
    c.nodes[idx].inS = 1;
    c.sLen++;
}

void qRemove(LirsCache* c, int idx) {
    if (!c.nodes[idx].inQ) return;
    int p = c.nodes[idx].qPrev;
    int n = c.nodes[idx].qNext;
    if (p >= 0) c.nodes[p].qNext = n;
    else c.qHead = n;
    if (n >= 0) c.nodes[n].qPrev = p;
    else c.qTail = p;
    c.nodes[idx].qPrev = -1;
    c.nodes[idx].qNext = -1;
    c.nodes[idx].inQ = 0;
}

void qPushBack(LirsCache* c, int idx) {
    if (c.nodes[idx].inQ) qRemove(c, idx);
    c.nodes[idx].qPrev = c.qTail;
    c.nodes[idx].qNext = -1;
    if (c.qTail >= 0) c.nodes[c.qTail].qNext = idx;
    c.qTail = idx;
    if (c.qHead < 0) c.qHead = idx;
    c.nodes[idx].inQ = 1;
}

int qPopFront(LirsCache* c) {
    int idx = c.qHead;
    if (idx < 0) return -1;
    qRemove(c, idx);
    return idx;
}

void sPrune(LirsCache* c) {
    while (c.sTail >= 0) {
        int b = c.sTail;
        if (c.nodes[b].status == ST_LIR) break;
        sRemove(c, b);
        if (c.nodes[b].status == ST_HIR_NONRES) {
            htRemove(c, c.nodes[b].key);
            freeNode(c, b);
        }
    }
}

void evictOldestNonResInS(LirsCache* c) {
    int cur = c.sTail;
    while (cur >= 0) {
        int prev = c.nodes[cur].sPrev;
        if (c.nodes[cur].status == ST_HIR_NONRES) {
            sRemove(c, cur);
            htRemove(c, c.nodes[cur].key);
            freeNode(c, cur);
            return;
        }
        cur = prev;
    }
}

bool lirsAccess(LirsCache* c, uint key) {
    c.accesses++;
    int idx = htFind(c, key);

    if (idx >= 0 && c.nodes[idx].status == ST_LIR) {
        c.hits++;
        bool wasBottom = (c.sTail == idx);
        sPushTop(c, idx);
        if (wasBottom) sPrune(c);
        return true;
    }

    if (idx >= 0 && c.nodes[idx].status == ST_HIR_RES) {
        c.hits++;
        bool wasInS = (c.nodes[idx].inS != 0);
        sPushTop(c, idx);
        if (wasInS) {
            qRemove(c, idx);
            if (c.hirResCount > 0) c.hirResCount--;
            c.nodes[idx].status = ST_LIR;
            c.lirCount++;
            c.promotions++;
            if (c.lirCount > CAP_LIR && c.sTail >= 0) {
                int bot = c.sTail;
                sRemove(c, bot);
                c.nodes[bot].status = ST_HIR_RES;
                c.lirCount--;
                c.hirResCount++;
                c.demotions++;
                qPushBack(c, bot);
                sPrune(c);
            }
        } else {
            qPushBack(c, idx);
        }
        return true;
    }

    // Miss or HIR_NONRES
    if (c.lirCount < CAP_LIR) {
        if (idx < 0) {
            if (c.freeHead < 0) evictOldestNonResInS(c);
            idx = allocNode(c);
            if (idx < 0) return false;
            c.nodes[idx].key = key;
            htInsert(c, key, idx);
        }
        c.nodes[idx].status = ST_LIR;
        c.lirCount++;
        sPushTop(c, idx);
        return false;
    }

    if (c.hirResCount >= CAP_HIR) {
        int ev = qPopFront(c);
        if (ev >= 0) {
            if (c.hirResCount > 0) c.hirResCount--;
            c.evictions++;
            if (c.nodes[ev].inS) {
                c.nodes[ev].status = ST_HIR_NONRES;
            } else {
                htRemove(c, c.nodes[ev].key);
                freeNode(c, ev);
            }
        }
    }

    if (idx >= 0 && c.nodes[idx].status == ST_HIR_NONRES) {
        c.nonResHits++;
        c.promotions++;
        sPushTop(c, idx);
        c.nodes[idx].status = ST_LIR;
        c.lirCount++;
        if (c.sTail >= 0) {
            int bot = c.sTail;
            sRemove(c, bot);
            c.nodes[bot].status = ST_HIR_RES;
            c.lirCount--;
            c.hirResCount++;
            c.demotions++;
            qPushBack(c, bot);
            sPrune(c);
        }
    } else {
        if (c.sLen >= MAX_S_LEN || c.freeHead < 0) {
            evictOldestNonResInS(c);
        }
        idx = allocNode(c);
        if (idx < 0) return false;
        c.nodes[idx].key = key;
        c.nodes[idx].status = ST_HIR_RES;
        c.hirResCount++;
        htInsert(c, key, idx);
        sPushTop(c, idx);
        qPushBack(c, idx);
    }

    while (c.sLen > MAX_S_LEN) {
        evictOldestNonResInS(c);
    }
    return false;
}
