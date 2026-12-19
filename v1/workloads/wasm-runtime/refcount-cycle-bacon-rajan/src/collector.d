module collector;

import node;

extern(C) @nogc nothrow:

struct CollectorStats {
    uint acyclicFrees;
    uint cyclicFrees;
    uint rootsScanned;
    uint grayMarks;
    uint blackResurrections;
    uint whiteCollects;
    uint gcRuns;
}

struct BaconRajanGC {
    NodePool* pool;
    uint[MAX_NODES] roots;
    uint rootCount;
    uint[MAX_NODES * 2] workStack;
    uint[MAX_NODES] oracleVisited;
    uint[MAX_NODES] oracleInDeg;
    CollectorStats stats;
}

void initGC(BaconRajanGC* gc, NodePool* pool) {
    gc.pool = pool;
    gc.rootCount = 0;
    gc.stats.acyclicFrees = 0;
    gc.stats.cyclicFrees = 0;
    gc.stats.rootsScanned = 0;
    gc.stats.grayMarks = 0;
    gc.stats.blackResurrections = 0;
    gc.stats.whiteCollects = 0;
    gc.stats.gcRuns = 0;
}

private void possibleRoot(BaconRajanGC* gc, uint s) {
    ActorNode* n = &gc.pool.nodes[s];
    if (n.color != COLOR_PURPLE) {
        n.color = COLOR_PURPLE;
        if (!n.buffered) {
            n.buffered = 1;
            if (gc.rootCount < MAX_NODES) {
                gc.roots[gc.rootCount++] = s;
            }
        }
    }
}

void retain(BaconRajanGC* gc, uint s) {
    if (s == INVALID_NODE) return;
    ActorNode* n = &gc.pool.nodes[s];
    n.rc++;
    n.color = COLOR_BLACK;
}

void release(BaconRajanGC* gc, uint root) {
    if (root == INVALID_NODE) return;
    uint sp = 0;
    ActorNode* rn = &gc.pool.nodes[root];
    if (rn.rc == 0) return;
    rn.rc--;
    if (rn.rc > 0) {
        possibleRoot(gc, root);
        return;
    }

    gc.workStack[sp++] = root;
    while (sp > 0) {
        uint s = gc.workStack[--sp];
        ActorNode* sn = &gc.pool.nodes[s];
        uint ec = sn.edgeCount;
        for (uint i = 0; i < ec; i++) {
            uint child = sn.edges[i];
            if (child == INVALID_NODE) continue;
            ActorNode* cn = &gc.pool.nodes[child];
            if (!cn.active || cn.rc == 0) continue;
            cn.rc--;
            if (cn.rc == 0) {
                if (sp < MAX_NODES * 2) {
                    gc.workStack[sp++] = child;
                }
            } else {
                possibleRoot(gc, child);
            }
        }
        sn.edgeCount = 0;
        sn.color = COLOR_BLACK;
        if (!sn.buffered) {
            freeNodeRaw(gc.pool, s);
            gc.stats.acyclicFrees++;
        }
    }
}

bool addEdge(BaconRajanGC* gc, uint from, uint to) {
    if (from == INVALID_NODE || to == INVALID_NODE) return false;
    ActorNode* fn = &gc.pool.nodes[from];
    if (!fn.active || fn.edgeCount >= MAX_EDGES) return false;
    fn.edges[fn.edgeCount++] = to;
    retain(gc, to);
    return true;
}

bool replaceEdge(BaconRajanGC* gc, uint from, uint slot, uint newTo) {
    if (from == INVALID_NODE) return false;
    ActorNode* fn = &gc.pool.nodes[from];
    if (!fn.active || slot >= fn.edgeCount) return false;
    uint oldTo = fn.edges[slot];
    if (newTo != INVALID_NODE) {
        retain(gc, newTo);
    }
    fn.edges[slot] = newTo;
    if (oldTo != INVALID_NODE) {
        release(gc, oldTo);
    }
    return true;
}

private void markGray(BaconRajanGC* gc, uint root) {
    uint sp = 0;
    gc.workStack[sp++] = root;
    while (sp > 0) {
        uint s = gc.workStack[--sp];
        ActorNode* sn = &gc.pool.nodes[s];
        if (!sn.active || sn.color == COLOR_GRAY) continue;
        sn.color = COLOR_GRAY;
        gc.stats.grayMarks++;
        uint ec = sn.edgeCount;
        for (uint i = 0; i < ec; i++) {
            uint t = sn.edges[i];
            if (t == INVALID_NODE) continue;
            ActorNode* tn = &gc.pool.nodes[t];
            if (!tn.active) continue;
            if (tn.rc > 0) tn.rc--;
            if (tn.color != COLOR_GRAY && sp < MAX_NODES * 2) {
                gc.workStack[sp++] = t;
            }
        }
    }
}

private void scanBlack(BaconRajanGC* gc, uint root) {
    uint sp = 0;
    ActorNode* rn = &gc.pool.nodes[root];
    rn.color = COLOR_BLACK;
    gc.stats.blackResurrections++;
    gc.workStack[sp++] = root;
    while (sp > 0) {
        uint s = gc.workStack[--sp];
        ActorNode* sn = &gc.pool.nodes[s];
        uint ec = sn.edgeCount;
        for (uint i = 0; i < ec; i++) {
            uint t = sn.edges[i];
            if (t == INVALID_NODE) continue;
            ActorNode* tn = &gc.pool.nodes[t];
            if (!tn.active) continue;
            tn.rc++;
            if (tn.color != COLOR_BLACK) {
                tn.color = COLOR_BLACK;
                gc.stats.blackResurrections++;
                if (sp < MAX_NODES * 2) {
                    gc.workStack[sp++] = t;
                }
            }
        }
    }
}

private void scan(BaconRajanGC* gc, uint root) {
    // Use upper half of workStack for scan traversal so scanBlack can safely use lower half if needed
    uint[MAX_NODES] scanStack;
    uint sp = 0;
    scanStack[sp++] = root;
    while (sp > 0) {
        uint s = scanStack[--sp];
        ActorNode* sn = &gc.pool.nodes[s];
        if (!sn.active || sn.color != COLOR_GRAY) continue;
        if (sn.rc > 0) {
            scanBlack(gc, s);
        } else {
            sn.color = COLOR_WHITE;
            uint ec = sn.edgeCount;
            for (uint i = 0; i < ec; i++) {
                uint t = sn.edges[i];
                if (t == INVALID_NODE) continue;
                ActorNode* tn = &gc.pool.nodes[t];
                if (tn.active && tn.color == COLOR_GRAY && sp < MAX_NODES) {
                    scanStack[sp++] = t;
                }
            }
        }
    }
}

private void collectWhite(BaconRajanGC* gc, uint root) {
    uint sp = 0;
    gc.workStack[sp++] = root;
    while (sp > 0) {
        uint s = gc.workStack[--sp];
        ActorNode* sn = &gc.pool.nodes[s];
        if (!sn.active) continue;
        if (sn.color == COLOR_WHITE && !sn.buffered) {
            sn.color = COLOR_BLACK;
            uint ec = sn.edgeCount;
            for (uint i = 0; i < ec; i++) {
                uint t = sn.edges[i];
                if (t != INVALID_NODE && sp < MAX_NODES * 2) {
                    gc.workStack[sp++] = t;
                }
            }
            sn.edgeCount = 0;
            freeNodeRaw(gc.pool, s);
            gc.stats.cyclicFrees++;
            gc.stats.whiteCollects++;
        }
    }
}

void collectCycles(BaconRajanGC* gc) {
    gc.stats.gcRuns++;
    // 1. MarkRoots
    uint kept = 0;
    for (uint i = 0; i < gc.rootCount; i++) {
        uint s = gc.roots[i];
        ActorNode* sn = &gc.pool.nodes[s];
        if (!sn.active) continue;
        if (sn.color == COLOR_PURPLE && sn.rc > 0) {
            markGray(gc, s);
            gc.roots[kept++] = s;
            gc.stats.rootsScanned++;
        } else {
            sn.buffered = 0;
            if (sn.color == COLOR_BLACK && sn.rc == 0) {
                freeNodeRaw(gc.pool, s);
                gc.stats.acyclicFrees++;
            }
        }
    }
    gc.rootCount = kept;

    // 2. ScanRoots
    for (uint i = 0; i < gc.rootCount; i++) {
        scan(gc, gc.roots[i]);
    }

    // 3. CollectRoots
    for (uint i = 0; i < gc.rootCount; i++) {
        uint s = gc.roots[i];
        ActorNode* sn = &gc.pool.nodes[s];
        if (sn.active) {
            sn.buffered = 0;
            collectWhite(gc, s);
        }
    }
    gc.rootCount = 0;
}

// Independent mark-and-sweep oracle verifying zero leaked cycles, zero premature frees, and exact refcounts.
bool verifyHeapInvariants(BaconRajanGC* gc, const uint* extRoots, uint extCount) {
    for (uint i = 0; i < MAX_NODES; i++) {
        gc.oracleVisited[i] = 0;
        gc.oracleInDeg[i] = 0;
    }

    uint sp = 0;
    for (uint i = 0; i < extCount; i++) {
        uint r = extRoots[i];
        if (r == INVALID_NODE) continue;
        ActorNode* rn = &gc.pool.nodes[r];
        if (!rn.active) return false;
        gc.oracleInDeg[r]++;
        if (!gc.oracleVisited[r]) {
            gc.oracleVisited[r] = 1;
            gc.workStack[sp++] = r;
        }
    }

    uint reachable = 0;
    while (sp > 0) {
        uint u = gc.workStack[--sp];
        reachable++;
        ActorNode* un = &gc.pool.nodes[u];
        for (uint i = 0; i < un.edgeCount; i++) {
            uint v = un.edges[i];
            if (v == INVALID_NODE) continue;
            ActorNode* vn = &gc.pool.nodes[v];
            if (!vn.active) return false;
            gc.oracleInDeg[v]++;
            if (!gc.oracleVisited[v]) {
                gc.oracleVisited[v] = 1;
                gc.workStack[sp++] = v;
            }
        }
    }

    if (reachable != gc.pool.liveCount) return false;

    for (uint i = 0; i < MAX_NODES; i++) {
        if (gc.pool.nodes[i].active) {
            if (!gc.oracleVisited[i]) return false;
            if (gc.pool.nodes[i].rc != gc.oracleInDeg[i]) return false;
            if (gc.pool.nodes[i].color != COLOR_BLACK) return false;
            if (gc.pool.nodes[i].buffered != 0) return false;
        }
    }
    return true;
}
