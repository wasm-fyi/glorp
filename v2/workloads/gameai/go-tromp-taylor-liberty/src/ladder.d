module ladder;

import goboard;
import core.simd;

@nogc nothrow:

/// Returns true if empty intersection `sq` is a true or likely eye for `color`.
bool isEyeHeuristic(const GoBoard* b, int sq, ubyte color) {
    if (b.grid[sq] != STONE_EMPTY) return false;
    int nc = g_nbrCount[sq];
    for (int i = 0; i < nc; ++i) {
        if (b.grid[g_nbrs[sq][i]] != color) return false;
    }

    // Check diagonal corners: false eye if >= 2 enemy diagonals (or >= 1 on edge/corner).
    int dc = g_diagCount[sq];
    int enemyDiag = 0;
    for (int i = 0; i < dc; ++i) {
        ubyte c = b.grid[g_diags[sq][i]];
        if (c != STONE_EMPTY && c != color) enemyDiag++;
    }
    int maxAllowed = (dc == 4) ? 1 : 0;
    return enemyDiag <= maxAllowed;
}

/// Tactical ladder (Shicho) solver.
/// Returns true if `targetSq`'s group is captured under optimal play (up to maxDepth).
bool solveLadderCapture(GoBoard* b, int targetSq, bool defenderTurn, int depth, int maxDepth, ref uint nodesVisited) {
    nodesVisited++;
    if (b.grid[targetSq] == STONE_EMPTY) return true; // Already captured!
    if (depth >= maxDepth) return false;

    int targetRoot = findRoot(b, targetSq);
    ubyte targetColor = b.grid[targetRoot];
    ubyte attackerColor = (targetColor == STONE_BLACK) ? STONE_WHITE : STONE_BLACK;
    int libs = libCount(b.libs[targetRoot]);

    if (libs >= 3) return false; // Escaped: 3+ liberties cannot be forced in a ladder.
    if (libs == 0) return true;

    int[4] libList = void;
    int nLibs = extractLibs(b.libs[targetRoot], libList.ptr, 4);

    if (!defenderTurn) {
        // Attacker to move: try atari moves on target's liberties.
        if (libs == 1) return true; // Target already in atari on attacker's turn -> immediate capture.
        for (int i = 0; i < nLibs; ++i) {
            int mv = libList[i];
            MoveMark mark = saveMoveMark(b);
            if (playMove(b, mv, attackerColor, true, false)) {
                bool captured = solveLadderCapture(b, targetSq, true, depth + 1, maxDepth, nodesVisited);
                rollbackMove(b, mark);
                if (captured) return true;
            } else {
                rollbackMove(b, mark);
            }
        }
        return false;
    } else {
        // Defender to move: target is typically in atari (1 liberty) or 2 liberties.
        if (libs >= 2) return false; // Defender has 2+ liberties on their turn -> escapes!

        // Option 1: Extend on the single liberty.
        int escSq = libList[0];
        MoveMark mark = saveMoveMark(b);
        if (playMove(b, escSq, targetColor, true, false)) {
            int newRoot = findRoot(b, targetSq);
            int newLibs = libCount(b.libs[newRoot]);
            bool captured = true;
            if (newLibs >= 3) {
                captured = false; // Escaped!
            } else if (newLibs == 2) {
                captured = solveLadderCapture(b, targetSq, false, depth + 1, maxDepth, nodesVisited);
            }
            rollbackMove(b, mark);
            if (!captured) return false;
        } else {
            rollbackMove(b, mark);
        }

        // Option 2: Counter-capture any adjacent attacker chain that is in atari (1 liberty).
        int[16] candCaptures = void;
        int nCand = 0;
        int cur = targetRoot;
        do {
            int nc = g_nbrCount[cur];
            for (int i = 0; i < nc; ++i) {
                int nb = g_nbrs[cur][i];
                if (b.grid[nb] == attackerColor) {
                    int er = findRoot(b, nb);
                    if (libCount(b.libs[er]) == 1) {
                        int[2] eLib = void;
                        extractLibs(b.libs[er], eLib.ptr, 2);
                        int capSq = eLib[0];
                        bool seen = false;
                        for (int k = 0; k < nCand; ++k) {
                            if (candCaptures[k] == capSq) { seen = true; break; }
                        }
                        if (!seen && nCand < 16) candCaptures[nCand++] = capSq;
                    }
                }
            }
            cur = b.chainNext[cur];
        } while (cur != targetRoot);

        for (int i = 0; i < nCand; ++i) {
            MoveMark m2 = saveMoveMark(b);
            if (playMove(b, candCaptures[i], targetColor, true, false)) {
                int nr = findRoot(b, targetSq);
                int nl = libCount(b.libs[nr]);
                bool captured = true;
                if (nl >= 3) captured = false;
                else if (nl == 2) captured = solveLadderCapture(b, targetSq, false, depth + 1, maxDepth, nodesVisited);
                rollbackMove(b, m2);
                if (!captured) return false;
            } else {
                rollbackMove(b, m2);
            }
        }

        return true; // All escape attempts fail -> captured!
    }
}

struct TrompScore {
    int blackArea;
    int whiteArea;
    int dame;
    int trueEyesBlack;
    int trueEyesWhite;
    int netScoreX2; // (blackArea - whiteArea) * 2 - 15 (7.5 komi)
}

/// Exact Tromp-Taylor area scoring via BFS reachability over empty regions.
TrompScore computeTrompTaylorScore(const GoBoard* b) {
    TrompScore res;
    ubyte[BOARD_CELLS] visited;
    short[BOARD_CELLS] queue;
    short[BOARD_CELLS] region;

    for (int i = 0; i < BOARD_CELLS; ++i) {
        visited[i] = 0;
        if (b.grid[i] == STONE_BLACK) res.blackArea++;
        else if (b.grid[i] == STONE_WHITE) res.whiteArea++;
    }

    for (int sq = 0; sq < BOARD_CELLS; ++sq) {
        if (b.grid[sq] == STONE_EMPTY) {
            if (isEyeHeuristic(b, sq, STONE_BLACK)) res.trueEyesBlack++;
            else if (isEyeHeuristic(b, sq, STONE_WHITE)) res.trueEyesWhite++;
        }
        if (b.grid[sq] != STONE_EMPTY || visited[sq] != 0) continue;

        int qHead = 0;
        int qTail = 0;
        int regLen = 0;
        queue[qTail++] = cast(short)sq;
        visited[sq] = 1;
        bool touchesBlack = false;
        bool touchesWhite = false;

        while (qHead < qTail) {
            int cur = queue[qHead++];
            region[regLen++] = cast(short)cur;
            int nc = g_nbrCount[cur];
            for (int i = 0; i < nc; ++i) {
                int nb = g_nbrs[cur][i];
                ubyte c = b.grid[nb];
                if (c == STONE_EMPTY) {
                    if (visited[nb] == 0) {
                        visited[nb] = 1;
                        queue[qTail++] = cast(short)nb;
                    }
                } else if (c == STONE_BLACK) {
                    touchesBlack = true;
                } else {
                    touchesWhite = true;
                }
            }
        }

        if (touchesBlack && !touchesWhite) res.blackArea += regLen;
        else if (touchesWhite && !touchesBlack) res.whiteArea += regLen;
        else res.dame += regLen;
    }

    res.netScoreX2 = (res.blackArea - res.whiteArea) * 2 - 15;
    return res;
}
