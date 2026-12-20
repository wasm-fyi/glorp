module deadlock;

import types;

// Computes the player's reachable empty-cell bitset via BFS avoiding boxes,
// and returns the smallest reachable cell index (canonical player position).
int computeReachable(
    const ref Level lvl,
    const ref Bitset128 boxMask,
    int playerCell,
    out Bitset128 reachMask
) @nogc nothrow {
    reachMask = Bitset128.zero();
    reachMask.set(playerCell);

    ubyte[MAX_CELLS] q;
    int qh = 0, qt = 0;
    q[qt++] = cast(ubyte)playerCell;
    int minCell = playerCell;

    while (qh < qt) {
        int cur = q[qh++];
        if (cur < minCell) minCell = cur;
        for (int d = 0; d < 4; d++) {
            int nb = lvl.adj[cur][d];
            if (nb < 0) continue;
            if (reachMask.test(nb) || boxMask.test(nb)) continue;
            reachMask.set(nb);
            q[qt++] = cast(ubyte)nb;
        }
    }
    return minCell;
}

// Fast 2x2 solid block check around a newly placed box at cell c.
// If any 2x2 quadrant touching c is completely filled with walls+boxes and contains
// at least one box NOT on a goal, it is an immediate freeze deadlock.
bool is2x2Deadlock(
    const ref Level lvl,
    const ref Bitset128 boxMask,
    int c
) @nogc nothrow {
    int r = lvl.cellRow[c];
    int col = lvl.cellCol[c];

    static immutable int[4] offR = [-1, -1, 0, 0];
    static immutable int[4] offC = [-1, 0, -1, 0];

    for (int q = 0; q < 4; q++) {
        int r0 = r + offR[q];
        int c0 = col + offC[q];
        bool allSolid = true;
        bool hasNonGoalBox = false;

        for (int dr = 0; dr < 2 && allSolid; dr++) {
            for (int dc = 0; dc < 2; dc++) {
                int rr = r0 + dr;
                int cc = c0 + dc;
                if (rr < 0 || rr >= lvl.height || cc < 0 || cc >= lvl.width) {
                    continue; // outside boundary acts as wall
                }
                short cid = lvl.gridToCell[cc][rr];
                if (cid < 0) {
                    continue; // wall
                }
                if (boxMask.test(cid)) {
                    if (!lvl.goalMask.test(cid)) {
                        hasNonGoalBox = true;
                    }
                } else {
                    allSolid = false;
                    break;
                }
            }
        }
        if (allSolid && hasNonGoalBox) {
            return true;
        }
    }
    return false;
}

// Pure, assumption-safe recursive freeze deadlock check (Junghanns / Rolling Stone).
// Returns true iff box at cell c is provably immovable given all boxes in `visiting`
// are temporarily treated as walls (and without polluting any external cache).
private bool isBoxFrozenPure(
    const ref Level lvl,
    const ref Bitset128 boxMask,
    Bitset128 visiting,
    int c
) @nogc nothrow {
    visiting.set(c);

    // Check horizontal blockage (W / E)
    bool blockedH = false;
    int w = lvl.adj[c][DIR_W];
    int e = lvl.adj[c][DIR_E];
    if (w < 0 || e < 0) {
        blockedH = true;
    } else if (lvl.deadMask.test(w) && lvl.deadMask.test(e)) {
        blockedH = true;
    } else if (boxMask.test(w) && (visiting.test(w) || isBoxFrozenPure(lvl, boxMask, visiting, w))) {
        blockedH = true;
    } else if (boxMask.test(e) && (visiting.test(e) || isBoxFrozenPure(lvl, boxMask, visiting, e))) {
        blockedH = true;
    }

    if (!blockedH) return false;

    // Check vertical blockage (N / S)
    int n = lvl.adj[c][DIR_N];
    int s = lvl.adj[c][DIR_S];
    if (n < 0 || s < 0) {
        return true;
    }
    if (lvl.deadMask.test(n) && lvl.deadMask.test(s)) {
        return true;
    }
    if (boxMask.test(n) && (visiting.test(n) || isBoxFrozenPure(lvl, boxMask, visiting, n))) {
        return true;
    }
    if (boxMask.test(s) && (visiting.test(s) || isBoxFrozenPure(lvl, boxMask, visiting, s))) {
        return true;
    }

    return false;
}

// Checks if the newly pushed box (or any directly adjacent non-goal box)
// is now permanently frozen off-goal.
bool isFreezeDeadlock(
    const ref Level lvl,
    const ref Bitset128 boxMask,
    int pushedCell
) @nogc nothrow {
    if (is2x2Deadlock(lvl, boxMask, pushedCell)) {
        return true;
    }

    Bitset128 emptyVis = Bitset128.zero();
    if (!lvl.goalMask.test(pushedCell) && isBoxFrozenPure(lvl, boxMask, emptyVis, pushedCell)) {
        return true;
    }

    // Check any directly adjacent non-goal boxes whose blockage status may have changed
    for (int d = 0; d < 4; d++) {
        int nb = lvl.adj[pushedCell][d];
        if (nb >= 0 && boxMask.test(nb) && !lvl.goalMask.test(nb)) {
            if (isBoxFrozenPure(lvl, boxMask, emptyVis, nb)) {
                return true;
            }
        }
    }
    return false;
}

// Sound PI-Corral detector & move filter:
//   0 = normal (no corral restriction)
//   1 = provably dead corral (uncovered goal inside unreachable region with zero possible inward pushes)
//   2 = sound PI-corral active (only pushes of boxes in corralBoxMask need to be explored)
int analyzeCorrals(
    const ref Level lvl,
    const ref Bitset128 boxMask,
    const ref Bitset128 reachMask,
    out Bitset128 corralBoxMask
) @nogc nothrow {
    corralBoxMask = Bitset128.zero();

    Bitset128 occ = reachMask.bitOr(boxMask);
    Bitset128 unreach = lvl.allMask.bitAndNot(occ);
    if (unreach.empty()) return 0;

    Bitset128 visited = Bitset128.zero();
    ubyte[MAX_CELLS] q;

    Bitset128 rem = unreach;
    while (!rem.empty()) {
        int seed = firstSetBit(rem);
        if (seed < 0) break;

        Bitset128 comp = Bitset128.zero();
        Bitset128 borderBoxes = Bitset128.zero();
        int qh = 0, qt = 0;
        q[qt++] = cast(ubyte)seed;
        comp.set(seed);
        visited.set(seed);
        rem.clear(seed);

        while (qh < qt) {
            int cur = q[qh++];
            for (int d = 0; d < 4; d++) {
                int nb = lvl.adj[cur][d];
                if (nb < 0) continue;
                if (boxMask.test(nb)) {
                    borderBoxes.set(nb);
                } else if (unreach.test(nb) && !visited.test(nb)) {
                    visited.set(nb);
                    comp.set(nb);
                    rem.clear(nb);
                    q[qt++] = cast(ubyte)nb;
                }
            }
        }

        // Only consider corrals that contain an uncovered goal or border an off-goal box
        bool hasUncoveredGoal = comp.intersects(lvl.goalMask);
        bool hasNonGoalBorder = !borderBoxes.bitAndNot(lvl.goalMask).empty();
        if (!hasUncoveredGoal && !hasNonGoalBorder) {
            continue;
        }

        // Sound I-corral check:
        // Every border box must have NO possible push (now OR after moving other boxes)
        // that pushes it OUTSIDE `comp` (ignoring pushes from inside `comp` where player cannot be).
        bool isSoundICorral = true;
        int currentLegalPushes = 0;
        int potentialPushes = 0;

        Bitset128 bb = borderBoxes;
        while (!bb.empty()) {
            int bc = firstSetBit(bb);
            bb.clear(bc);
            for (int d = 0; d < 4; d++) {
                int from = lvl.adj[bc][OPP_DIR[d]];
                int to = lvl.adj[bc][d];
                if (from < 0 || to < 0) continue;
                if (comp.test(from)) continue; // player cannot stand inside unreachable corral

                // Could a push in direction d ever happen (either now or if another box moves)?
                if (!lvl.deadMask.test(to)) {
                    potentialPushes++;
                    if (!comp.test(to)) {
                        // Border box could be pushed outside the corral (now or later)
                        isSoundICorral = false;
                    }
                }

                // Is this push currently legal right now?
                if (reachMask.test(from) && !boxMask.test(to) && !lvl.deadMask.test(to)) {
                    currentLegalPushes++;
                }
            }
        }

        if (potentialPushes == 0 && hasUncoveredGoal) {
            // Unreachable goal pocket where NO border box can ever be pushed into non-deadlock
            return 1;
        }

        if (isSoundICorral && currentLegalPushes > 0) {
            corralBoxMask = borderBoxes;
            return 2;
        }
    }

    return 0;
}
