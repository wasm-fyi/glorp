module solver;

import types;
import hungarian;
import deadlock;
import zobrist_tt;

struct SolverContext {
    ZobristTT tt;
    PushMove[MAX_DEPTH] solution;
    ulong[MAX_DEPTH] pathKeys;
    int solutionLen;
    int currentBound;
    int nextBound;
    bool found;
}

// Compute boxes-only Zobrist hash
private ulong computeBoxHash(const ref Level lvl, const ubyte* boxes, int k) @nogc nothrow pure {
    ulong h = 0;
    for (int i = 0; i < k; i++) {
        h ^= lvl.zobristBox[boxes[i]];
    }
    return h;
}

// Minimum push distance from a single cell to any goal (for move ordering)
private int minGoalDist(const ref Level lvl, int cell) @nogc nothrow pure {
    int best = INF_DIST;
    for (int g = 0; g < lvl.numBoxes; g++) {
        int d = lvl.distMatrix[cell][g];
        if (d < best) best = d;
    }
    return best;
}

// Recursive IDA* DFS search
private bool dfs(
    const ref Level lvl,
    ref SolverContext ctx,
    ref SolveStats stats,
    ref ubyte[MAX_BOXES] boxes,
    ref Bitset128 boxMask,
    int playerCell,
    ulong boxHash,
    int g,
    int depth,
    int lastBoxIdx
) @nogc nothrow {
    stats.nodes++;

    // Goal test: all boxes on goal squares
    if (boxMask.equals(lvl.goalMask)) {
        ctx.solutionLen = depth;
        ctx.found = true;
        return true;
    }

    if (depth >= MAX_DEPTH - 1) {
        return false;
    }

    // Player reachability & canonical player cell
    Bitset128 reachMask;
    int canonPlayer = computeReachable(lvl, boxMask, playerCell, reachMask);
    ulong fullKey = boxHash ^ lvl.zobristPlayer[canonPlayer];

    // Check current DFS branch for cycles
    for (int i = 0; i < depth; i++) {
        if (ctx.pathKeys[i] == fullKey) {
            return false;
        }
    }

    // Zobrist TT probe (cycle pruning + cached Hungarian lower bound)
    int cachedH = -1;
    if (ctx.tt.probe(fullKey, boxHash, g, cachedH)) {
        stats.ttHits++;
        return false;
    }

    int h;
    if (cachedH >= 0) {
        h = cachedH;
    } else {
        h = hungarianLowerBound(lvl, boxes.ptr, lvl.numBoxes);
    }

    if (h >= INF_DIST) {
        stats.deadHungarian++;
        return false;
    }

    int f = g + h;
    if (f > ctx.currentBound) {
        if (f < ctx.nextBound) {
            ctx.nextBound = f;
        }
        ctx.tt.store(fullKey, boxHash, g, h);
        return false;
    }

    ctx.tt.store(fullKey, boxHash, g, h);
    ctx.pathKeys[depth] = fullKey;

    // PI-Corral deadlock detection & sound move restriction
    Bitset128 corralBoxes;
    int corralStatus = analyzeCorrals(lvl, boxMask, reachMask, corralBoxes);
    if (corralStatus == 1) {
        stats.deadCorral++;
        return false;
    }
    bool restrictToCorral = (corralStatus == 2);
    if (restrictToCorral) {
        stats.corralPrunes++;
    }

    // Generate candidate legal pushes (with tunnel macro expansion & freeze checks)
    PushMove[MAX_BOXES * 4] moves;
    int moveCount = 0;

    for (int bi = 0; bi < lvl.numBoxes; bi++) {
        int bc = boxes[bi];
        if (restrictToCorral && !corralBoxes.test(bc)) {
            continue;
        }

        for (int d = 0; d < 4; d++) {
            int pullCell = lvl.adj[bc][OPP_DIR[d]];
            int dst = lvl.adj[bc][d];
            if (pullCell < 0 || dst < 0) continue;
            if (!reachMask.test(pullCell)) continue;
            if (boxMask.test(dst)) continue;
            if (lvl.deadMask.test(dst)) {
                stats.deadSimple++;
                continue;
            }

            // Apply tunnel macro: if box enters a 1-wide straight tunnel (non-goal),
            // advance through the tunnel until exiting, hitting a goal, or blocked.
            int cur = dst;
            int steps = 1;
            while (lvl.tunnelMask[d].test(cur)) {
                int nxt = lvl.adj[cur][d];
                if (nxt < 0 || boxMask.test(nxt) || lvl.deadMask.test(nxt)) break;
                cur = nxt;
                steps++;
                if (lvl.goalMask.test(cur)) break;
            }
            if (steps > 1) {
                stats.tunnelMacros++;
            }

            // Quick bound check before deadlock test
            if (g + steps > ctx.currentBound) {
                int estF = g + steps;
                if (estF < ctx.nextBound) ctx.nextBound = estF;
                continue;
            }

            // Speculative freeze deadlock check at destination
            Bitset128 nextMask = boxMask;
            nextMask.clear(bc);
            nextMask.set(cur);
            if (!lvl.goalMask.test(cur) && isFreezeDeadlock(lvl, nextMask, cur)) {
                stats.deadFreeze++;
                continue;
            }

            // Heuristic ordering priority (lower is explored first)
            int dOld = minGoalDist(lvl, bc);
            int dNew = minGoalDist(lvl, cur);
            int key = (dNew - dOld) * 16;
            if (lvl.goalMask.test(cur)) key -= 24;
            if (lvl.goalMask.test(bc) && !lvl.goalMask.test(cur)) key += 20;
            if (bi == lastBoxIdx) key -= 6; // inertia bonus
            key += steps * 2;

            PushMove pm;
            pm.boxIdx = cast(ubyte)bi;
            pm.dir = cast(ubyte)d;
            pm.steps = cast(ubyte)steps;
            pm.startCell = cast(ubyte)bc;
            pm.endCell = cast(ubyte)cur;
            pm.orderKey = cast(short)key;

            // Insertion sort into moves[]
            int ins = moveCount;
            while (ins > 0 && moves[ins - 1].orderKey > pm.orderKey) {
                moves[ins] = moves[ins - 1];
                ins--;
            }
            moves[ins] = pm;
            moveCount++;
        }
    }

    // Explore ordered pushes
    for (int i = 0; i < moveCount; i++) {
        PushMove m = moves[i];
        int bi = m.boxIdx;
        int oldCell = m.startCell;
        int newCell = m.endCell;

        // Player ends up immediately behind the box at its final destination
        int newPlayer = lvl.adj[newCell][OPP_DIR[m.dir]];

        boxes[bi] = cast(ubyte)newCell;
        boxMask.clear(oldCell);
        boxMask.set(newCell);
        ulong nextBoxHash = boxHash ^ lvl.zobristBox[oldCell] ^ lvl.zobristBox[newCell];

        ctx.solution[depth] = m;

        if (dfs(lvl, ctx, stats, boxes, boxMask, newPlayer, nextBoxHash, g + m.steps, depth + 1, bi)) {
            return true;
        }

        // Undo
        boxes[bi] = cast(ubyte)oldCell;
        boxMask.clear(newCell);
        boxMask.set(oldCell);
    }

    return false;
}

// Independent solution replay verifier:
// Replays every macro push step-by-step from the initial board state, verifying
// player reachability, collision-free pushes, and final goal completion.
bool verifySolution(const ref Level lvl, const ref SolverContext ctx, out int totalPushes, out ulong solHash) @nogc nothrow {
    ubyte[MAX_BOXES] boxes;
    Bitset128 boxMask = Bitset128.zero();
    for (int i = 0; i < lvl.numBoxes; i++) {
        boxes[i] = lvl.initBoxes[i];
        boxMask.set(boxes[i]);
    }
    int player = lvl.initPlayer;
    totalPushes = 0;
    solHash = 0xcbf29ce484222325UL;

    for (int s = 0; s < ctx.solutionLen; s++) {
        PushMove m = ctx.solution[s];
        int bi = m.boxIdx;
        int d = m.dir;
        if (bi < 0 || bi >= lvl.numBoxes) return false;
        if (boxes[bi] != m.startCell) return false;

        // Verify player can walk to the pushing square before the first push
        Bitset128 reach;
        computeReachable(lvl, boxMask, player, reach);
        int pushFrom = lvl.adj[boxes[bi]][OPP_DIR[d]];
        if (pushFrom < 0 || !reach.test(pushFrom)) return false;

        // Execute each single step of the (possibly tunnel-macro) push
        for (int step = 0; step < m.steps; step++) {
            int cur = boxes[bi];
            int nxt = lvl.adj[cur][d];
            if (nxt < 0 || boxMask.test(nxt)) return false;
            boxMask.clear(cur);
            boxMask.set(nxt);
            boxes[bi] = cast(ubyte)nxt;
            player = cur;
            totalPushes++;
            solHash = mix64(solHash, (cast(ulong)cur << 16) | (cast(ulong)nxt << 8) | cast(ulong)d);
        }
        if (boxes[bi] != m.endCell) return false;
    }

    return boxMask.equals(lvl.goalMask);
}

// Top-level IDA* optimal solver for a single Sokoban level
void solveLevel(const ref Level lvl, ref SolverContext ctx, out SolveStats stats) @nogc nothrow {
    stats = SolveStats.init;
    ctx.tt.beginLevel();
    ctx.solutionLen = 0;
    ctx.found = false;

    ubyte[MAX_BOXES] boxes;
    Bitset128 boxMask = Bitset128.zero();
    for (int i = 0; i < lvl.numBoxes; i++) {
        boxes[i] = lvl.initBoxes[i];
        boxMask.set(boxes[i]);
    }

    ulong boxHash = computeBoxHash(lvl, boxes.ptr, lvl.numBoxes);
    int h0 = hungarianLowerBound(lvl, boxes.ptr, lvl.numBoxes);
    if (h0 >= INF_DIST) {
        stats.deadHungarian++;
        return;
    }

    int bound = h0;
    enum int MAX_PUSH_BOUND = 90;
    while (bound <= MAX_PUSH_BOUND) {
        ctx.currentBound = bound;
        ctx.nextBound = INF_DIST;
        ctx.tt.beginIteration();

        if (dfs(lvl, ctx, stats, boxes, boxMask, lvl.initPlayer, boxHash, 0, 0, -1)) {
            stats.solved = true;
            stats.optimalPushes = bound;
            stats.solutionSteps = ctx.solutionLen;
            int verifiedPushes = 0;
            ulong solHash = 0;
            stats.verified = verifySolution(lvl, ctx, verifiedPushes, solHash) && (verifiedPushes == bound);
            stats.solutionHash = solHash;
            return;
        }

        if (ctx.nextBound >= INF_DIST || ctx.nextBound <= bound) {
            break;
        }
        bound = ctx.nextBound;
    }
}
