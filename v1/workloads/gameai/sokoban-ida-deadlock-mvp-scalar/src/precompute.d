module precompute;

import types;

// Reverse pull-BFS from each goal to compute exact single-box minimum push distances
// and identify static (simple) deadlock squares and 1-wide tunnel corridors.
void precomputeLevel(ref Level lvl) @nogc nothrow {
    int n = lvl.numCells;
    int k = lvl.numBoxes;

    lvl.allMask = Bitset128.zero();
    for (int c = 0; c < n; c++) {
        lvl.allMask.set(c);
        for (int g = 0; g < MAX_BOXES; g++) {
            lvl.distMatrix[c][g] = INF_DIST;
        }
    }

    // Reverse pull-BFS from each goal cell
    ubyte[MAX_CELLS] queue;
    for (int g = 0; g < k; g++) {
        int gc = lvl.goalCells[g];
        lvl.distMatrix[gc][g] = 0;
        int qh = 0, qt = 0;
        queue[qt++] = cast(ubyte)gc;

        while (qh < qt) {
            int cur = queue[qh++];
            short nextDist = cast(short)(lvl.distMatrix[cur][g] + 1);
            for (int d = 0; d < 4; d++) {
                // To pull a box from cur -> prev in direction d,
                // player must stand at pullStand = adj[prev][d]
                int prev = lvl.adj[cur][d];
                if (prev < 0) continue;
                int pullStand = lvl.adj[prev][d];
                if (pullStand < 0) continue;
                if (lvl.distMatrix[prev][g] == INF_DIST) {
                    lvl.distMatrix[prev][g] = nextDist;
                    queue[qt++] = cast(ubyte)prev;
                }
            }
        }
    }

    // Static (simple) deadlock detection: unreachable from all goals
    lvl.deadMask = Bitset128.zero();
    for (int c = 0; c < n; c++) {
        bool reachable = false;
        for (int g = 0; g < k; g++) {
            if (lvl.distMatrix[c][g] < INF_DIST) {
                reachable = true;
                break;
            }
        }
        if (!reachable) {
            lvl.deadMask.set(c);
        }
    }

    // Tunnel detection:
    // A non-goal cell c is a 1-wide tunnel for push direction d if:
    //   - moving straight (d) and coming from (opp(d)) are both open playable cells, AND
    //   - both perpendicular neighbors are walls (so box & player cannot bypass sideways)
    for (int d = 0; d < 4; d++) {
        lvl.tunnelMask[d] = Bitset128.zero();
    }
    for (int c = 0; c < n; c++) {
        if (lvl.goalMask.test(c) || lvl.deadMask.test(c)) continue;
        bool wallN = (lvl.adj[c][DIR_N] < 0);
        bool wallS = (lvl.adj[c][DIR_S] < 0);
        bool wallW = (lvl.adj[c][DIR_W] < 0);
        bool wallE = (lvl.adj[c][DIR_E] < 0);

        // Horizontal corridor (walls North & South)
        if (wallN && wallS && !wallW && !wallE) {
            lvl.tunnelMask[DIR_W].set(c);
            lvl.tunnelMask[DIR_E].set(c);
        }
        // Vertical corridor (walls West & East)
        if (wallW && wallE && !wallN && !wallS) {
            lvl.tunnelMask[DIR_N].set(c);
            lvl.tunnelMask[DIR_S].set(c);
        }
    }

    // Deterministic SplitMix64 Zobrist tables seeded by level id
    ulong seed = 0x504b4f42414e0001UL ^ (cast(ulong)(lvl.id + 1) * 0x9e3779b97f4a7c15UL);
    for (int c = 0; c < MAX_CELLS; c++) {
        lvl.zobristBox[c] = splitmix64(seed);
        lvl.zobristPlayer[c] = splitmix64(seed);
    }
}
