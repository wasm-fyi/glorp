module search;

import bitboard;
import movegen;

@nogc nothrow:

enum int INF = 30000;
enum int MATE_SCORE = 20000;
enum int TT_SIZE = 16384;
enum int TT_MASK = TT_SIZE - 1;

enum ubyte TT_EXACT = 0;
enum ubyte TT_LOWER = 1;
enum ubyte TT_UPPER = 2;

struct TTEntry {
    ulong key;
    uint bestFrom;
    uint bestTo;
    short score;
    byte depth;
    ubyte flag;
}

__gshared TTEntry[TT_SIZE] g_tt;
__gshared uint[32][2] g_killersFrom;
__gshared uint[32][2] g_killersTo;
__gshared ulong g_nodes;

void resetSearchTables() {
    for (int i = 0; i < TT_SIZE; i++) {
        g_tt[i].key = 0;
        g_tt[i].depth = -1;
    }
    for (int p = 0; p < 32; p++) {
        g_killersFrom[0][p] = 0;
        g_killersFrom[1][p] = 0;
        g_killersTo[0][p] = 0;
        g_killersTo[1][p] = 0;
    }
    g_nodes = 0;
}

private void scoreMoves(ref const MoveList list, uint ttFrom, uint ttTo, int ply, ref int[64] scores, ubyte stm) {
    uint crownMask = (stm == 0) ? BLACK_CROWN_ROW : WHITE_CROWN_ROW;
    for (int i = 0; i < list.count; i++) {
        ref const Move m = list.moves[i];
        int s = 0;
        if (m.fromMask == ttFrom && m.toMask == ttTo) {
            s = 100000;
        } else if (m.numCaps > 0) {
            s = 20000 + cast(int)m.numCaps * 1000;
            if ((m.toMask & crownMask) != 0 && !m.isKing) s += 500;
        } else {
            if (ply < 32) {
                if (m.fromMask == g_killersFrom[0][ply] && m.toMask == g_killersTo[0][ply]) s = 9000;
                else if (m.fromMask == g_killersFrom[1][ply] && m.toMask == g_killersTo[1][ply]) s = 8000;
            }
            if ((m.toMask & crownMask) != 0 && !m.isKing) s += 4000;
            if ((m.toMask & CENTER_8) != 0) s += 200;
        }
        scores[i] = s;
    }
}

private void pickBestMove(ref MoveList list, ref int[64] scores, int startIdx) {
    int bestI = startIdx;
    int bestS = scores[startIdx];
    for (int j = startIdx + 1; j < list.count; j++) {
        if (scores[j] > bestS) {
            bestS = scores[j];
            bestI = j;
        }
    }
    if (bestI != startIdx) {
        Move tmpM = list.moves[startIdx];
        list.moves[startIdx] = list.moves[bestI];
        list.moves[bestI] = tmpM;
        int tmpS = scores[startIdx];
        scores[startIdx] = scores[bestI];
        scores[bestI] = tmpS;
    }
}

private int quiescence(ref const Board b, int alpha, int beta, int qply) {
    g_nodes++;
    MoveList list = void;
    generateMoves(b, list);
    if (list.count == 0) {
        return -MATE_SCORE + qply;
    }
    if (!list.hasCapture || qply >= 8) {
        return evaluate(b);
    }

    int best = -INF;
    for (int i = 0; i < list.count; i++) {
        Board next = b;
        makeMove(next, list.moves[i]);
        int score = -quiescence(next, -beta, -alpha, qply + 1);
        if (score >= beta) return beta;
        if (score > best) best = score;
        if (score > alpha) alpha = score;
    }
    return best;
}

int alphaBeta(ref const Board b, int depth, int alpha, int beta, int ply) {
    g_nodes++;
    ulong key = hashBoard(b);
    uint idx = cast(uint)(key & TT_MASK);
    uint ttFrom = 0;
    uint ttTo = 0;

    if (g_tt[idx].key == key && g_tt[idx].depth >= 0) {
        ttFrom = g_tt[idx].bestFrom;
        ttTo = g_tt[idx].bestTo;
        if (g_tt[idx].depth >= depth) {
            int ttScore = g_tt[idx].score;
            if (g_tt[idx].flag == TT_EXACT) return ttScore;
            if (g_tt[idx].flag == TT_LOWER && ttScore >= beta) return ttScore;
            if (g_tt[idx].flag == TT_UPPER && ttScore <= alpha) return ttScore;
        }
    }

    MoveList list = void;
    generateMoves(b, list);
    if (list.count == 0) {
        return -MATE_SCORE + ply;
    }

    // Extend when forced capture or single forced move
    int effDepth = depth;
    if (list.count == 1 && ply < 16) effDepth += 1;

    if (effDepth <= 0) {
        if (list.hasCapture) {
            return quiescence(b, alpha, beta, 0);
        }
        return evaluate(b);
    }

    int[64] scores = void;
    scoreMoves(list, ttFrom, ttTo, ply, scores, b.stm);

    int origAlpha = alpha;
    int bestScore = -INF;
    uint bestFrom = list.moves[0].fromMask;
    uint bestTo = list.moves[0].toMask;

    for (int i = 0; i < list.count; i++) {
        pickBestMove(list, scores, i);
        Board next = b;
        makeMove(next, list.moves[i]);
        int score = -alphaBeta(next, effDepth - 1, -beta, -alpha, ply + 1);
        if (score > bestScore) {
            bestScore = score;
            bestFrom = list.moves[i].fromMask;
            bestTo = list.moves[i].toMask;
        }
        if (score > alpha) {
            alpha = score;
        }
        if (alpha >= beta) {
            if (!list.hasCapture && ply < 32) {
                g_killersFrom[1][ply] = g_killersFrom[0][ply];
                g_killersTo[1][ply] = g_killersTo[0][ply];
                g_killersFrom[0][ply] = list.moves[i].fromMask;
                g_killersTo[0][ply] = list.moves[i].toMask;
            }
            break;
        }
    }

    ubyte flag = TT_EXACT;
    if (bestScore <= origAlpha) flag = TT_UPPER;
    else if (bestScore >= beta) flag = TT_LOWER;

    if (g_tt[idx].key != key || g_tt[idx].depth <= effDepth) {
        g_tt[idx] = TTEntry(key, bestFrom, bestTo, cast(short)bestScore, cast(byte)effDepth, flag);
    }
    return bestScore;
}

struct SearchResult {
    Move bestMove;
    int score;
    ulong nodes;
}

SearchResult iterativeDeepening(ref const Board b, int maxDepth) {
    MoveList rootMoves = void;
    generateMoves(b, rootMoves);
    if (rootMoves.count == 0) {
        return SearchResult(Move(0, 0, 0, 0, 0), -MATE_SCORE, 1);
    }
    if (rootMoves.count == 1) {
        int s = alphaBeta(b, maxDepth, -INF, INF, 0);
        return SearchResult(rootMoves.moves[0], s, g_nodes);
    }

    Move bestMove = rootMoves.moves[0];
    int bestScore = 0;

    for (int d = 1; d <= maxDepth; d++) {
        int alpha = -INF;
        int beta = INF;
        if (d >= 4) {
            alpha = bestScore - 45;
            beta = bestScore + 45;
        }
        int score = alphaBeta(b, d, alpha, beta, 0);
        if (score <= alpha || score >= beta) {
            score = alphaBeta(b, d, -INF, INF, 0);
        }
        bestScore = score;
        ulong key = hashBoard(b);
        uint idx = cast(uint)(key & TT_MASK);
        if (g_tt[idx].key == key) {
            for (int i = 0; i < rootMoves.count; i++) {
                if (rootMoves.moves[i].fromMask == g_tt[idx].bestFrom &&
                    rootMoves.moves[i].toMask == g_tt[idx].bestTo) {
                    bestMove = rootMoves.moves[i];
                    break;
                }
            }
        }
    }
    return SearchResult(bestMove, bestScore, g_nodes);
}
