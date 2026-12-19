module tt;
import types;

const uint TT_SIZE = 65536;
const uint TT_MASK = TT_SIZE - 1;

const char TT_NONE  = 0;
const char TT_EXACT = 1;
const char TT_LOWER = 2;
const char TT_UPPER = 3;

struct TTEntry {
    ulong key;
    uint  best_move;
    short score;
    ichar depth;
    char  flag;
}

TTEntry[TT_SIZE] g_tt;

fn void tt_clear() {
    for (uint i = 0; i < TT_SIZE; i++) {
        g_tt[i].key = 0;
        g_tt[i].best_move = 0;
        g_tt[i].score = 0;
        g_tt[i].depth = 0;
        g_tt[i].flag = TT_NONE;
    }
}

fn int score_to_tt(int score, int ply) @inline {
    if (score > types::MATE_BOUND)  return score + ply;
    if (score < -types::MATE_BOUND) return score - ply;
    return score;
}

fn int score_from_tt(int score, int ply) @inline {
    if (score > types::MATE_BOUND)  return score - ply;
    if (score < -types::MATE_BOUND) return score + ply;
    return score;
}

fn bool tt_probe(ulong key, int depth, int alpha, int beta, int ply, int* out_score, uint* out_move) {
    uint idx = (uint)key & TT_MASK;
    TTEntry* e = &g_tt[idx];
    if (e.flag == TT_NONE || e.key != key) {
        *out_move = types::MOVE_NONE;
        return false;
    }

    *out_move = e.best_move;

    if ((int)e.depth >= depth) {
        int s = score_from_tt((int)e.score, ply);
        if (e.flag == TT_EXACT) {
            *out_score = s;
            return true;
        }
        if (e.flag == TT_LOWER && s >= beta) {
            *out_score = s;
            return true;
        }
        if (e.flag == TT_UPPER && s <= alpha) {
            *out_score = s;
            return true;
        }
    }
    return false;
}

fn void tt_store(ulong key, int depth, int score, char flag, uint best_move, int ply) {
    uint idx = (uint)key & TT_MASK;
    TTEntry* e = &g_tt[idx];

    // Depth-preferred replacement (always replace empty, same position, or shallower entry)
    bool same_key = (e.flag != TT_NONE && e.key == key);
    if (e.flag == TT_NONE || same_key || depth >= (int)e.depth - 1) {
        if (best_move != types::MOVE_NONE || !same_key) {
            e.best_move = best_move;
        }
        e.key   = key;
        e.score = (short)score_to_tt(score, ply);
        e.depth = (ichar)depth;
        e.flag  = flag;
    }
}
