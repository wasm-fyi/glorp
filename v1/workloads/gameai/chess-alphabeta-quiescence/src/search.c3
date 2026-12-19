module search;
import types;
import board;
import movegen;
import eval;
import tt;

struct SearchStats {
    ulong nodes;
    ulong qnodes;
    ulong tt_hits;
    ulong cutoffs;
    uint  best_move;
    int   best_score;
    int   depth_reached;
}

// Module-level global tables to keep Wasm stack frame tiny (< 64KB stack limit)
MoveList[types::MAX_PLY + 4] g_movelists;
uint[types::MAX_PLY * 2]     g_killers;
int[2 * 64 * 64]             g_history;
ulong[256]                   g_hash_stack;
int                          g_hash_ply;
uint                         g_root_best;
SearchStats                  g_stats;

fn void reset_search_tables() {
    tt::tt_clear();
    for (int i = 0; i < types::MAX_PLY * 2; i++) {
        g_killers[i] = types::MOVE_NONE;
    }
    for (int i = 0; i < 2 * 64 * 64; i++) {
        g_history[i] = 0;
    }
    g_hash_ply = 0;
    g_root_best = types::MOVE_NONE;
    g_stats.nodes = 0;
    g_stats.qnodes = 0;
    g_stats.tt_hits = 0;
    g_stats.cutoffs = 0;
    g_stats.best_move = types::MOVE_NONE;
    g_stats.best_score = 0;
    g_stats.depth_reached = 0;
}

fn bool is_repetition(ulong hash, int halfmove) @inline {
    if (halfmove < 4 || g_hash_ply < 2) return false;
    int min_idx = g_hash_ply - halfmove;
    if (min_idx < 0) min_idx = 0;
    for (int i = g_hash_ply - 2; i >= min_idx; i -= 2) {
        if (g_hash_stack[i] == hash) return true;
    }
    return false;
}

// Exact perft with optional incremental Zobrist hash verification at every node
fn ulong perft(Board* b, int depth, bool verify_hash, bool* hash_ok) {
    if (verify_hash && b.hash != board::compute_hash(b)) {
        *hash_ok = false;
    }
    if (depth == 0) return 1;

    MoveList* list = &g_movelists[depth];
    movegen::gen_all_moves(b, list);

    ulong nodes = 0;
    int us = b.side;
    Undo u;

    for (int i = 0; i < list.count; i++) {
        uint mv = list.moves[i];
        board::make_move(b, mv, &u);
        if (!board::in_check(b, us)) {
            nodes += perft(b, depth - 1, verify_hash, hash_ok);
        }
        board::unmake_move(b, mv, &u);
    }
    return nodes;
}

fn int qsearch(Board* b, int alpha, int beta, int ply) {
    g_stats.nodes++;
    g_stats.qnodes++;

    if (ply >= types::MAX_PLY - 1) {
        return eval::evaluate(b);
    }

    int stand_pat = eval::evaluate(b);
    if (stand_pat >= beta) {
        return beta;
    }

    // Delta pruning: if even winning a queen + margin cannot raise alpha, prune
    if (stand_pat + 1050 < alpha) {
        return alpha;
    }

    if (stand_pat > alpha) {
        alpha = stand_pat;
    }

    MoveList* list = &g_movelists[ply];
    movegen::gen_captures(b, list);
    movegen::score_captures(list);

    int us = b.side;
    Undo u;

    for (int i = 0; i < list.count; i++) {
        uint mv = movegen::pick_move(list, i);
        board::make_move(b, mv, &u);
        if (board::in_check(b, us)) {
            board::unmake_move(b, mv, &u);
            continue;
        }
        int score = -qsearch(b, -beta, -alpha, ply + 1);
        board::unmake_move(b, mv, &u);

        if (score >= beta) {
            g_stats.cutoffs++;
            return beta;
        }
        if (score > alpha) {
            alpha = score;
        }
    }

    return alpha;
}

fn int negamax_pvs(Board* b, int depth, int alpha, int beta, int ply, bool allow_null) {
    g_stats.nodes++;

    bool is_root = (ply == 0);
    bool is_pv = (beta - alpha) > 1;

    // Repetition and 50-move draw checks
    if (!is_root) {
        if (b.halfmove >= 100 || is_repetition(b.hash, b.halfmove)) {
            return 0;
        }
    }

    if (ply >= types::MAX_PLY - 1) {
        return eval::evaluate(b);
    }

    bool in_chk = board::in_check(b, b.side);
    if (in_chk && ply < types::MAX_PLY - 4) {
        depth++;
    }

    if (depth <= 0) {
        return qsearch(b, alpha, beta, ply);
    }

    // Mate distance pruning
    if (!is_root) {
        int m_alpha = -types::MATE_SCORE + ply;
        int m_beta  =  types::MATE_SCORE - ply - 1;
        if (alpha < m_alpha) alpha = m_alpha;
        if (beta > m_beta)   beta  = m_beta;
        if (alpha >= beta)   return alpha;
    }

    int orig_alpha = alpha;

    // Transposition Table probe
    int tt_score = 0;
    uint tt_move = types::MOVE_NONE;
    bool tt_hit = tt::tt_probe(b.hash, depth, alpha, beta, ply, &tt_score, &tt_move);
    if (tt_hit) {
        g_stats.tt_hits++;
        if (!is_pv && !is_root) {
            return tt_score;
        }
    }

    // Null-Move Pruning (R = 2)
    if (allow_null && !in_chk && !is_pv && !is_root && depth >= 3 && board::has_non_pawn_material(b, b.side)) {
        Undo nu;
        board::make_null_move(b, &nu);
        g_hash_stack[g_hash_ply++] = b.hash;
        int n_score = -negamax_pvs(b, depth - 3, -beta, -beta + 1, ply + 1, false);
        g_hash_ply--;
        board::unmake_null_move(b, &nu);

        if (n_score >= beta) {
            g_stats.cutoffs++;
            return beta;
        }
    }

    // Move generation and move ordering
    MoveList* list = &g_movelists[ply];
    movegen::gen_all_moves(b, list);
    uint k0 = g_killers[ply * 2];
    uint k1 = g_killers[ply * 2 + 1];
    movegen::score_moves(list, tt_move, k0, k1, b.side, &g_history[0]);

    int us = b.side;
    int legal_moves = 0;
    int best_score = -types::INF_SCORE;
    uint best_move = types::MOVE_NONE;
    Undo u;

    for (int i = 0; i < list.count; i++) {
        uint mv = movegen::pick_move(list, i);
        board::make_move(b, mv, &u);
        if (board::in_check(b, us)) {
            board::unmake_move(b, mv, &u);
            continue;
        }

        legal_moves++;
        g_hash_stack[g_hash_ply++] = b.hash;

        int score = 0;
        if (legal_moves == 1) {
            // Full-window search for the PV / first legal move
            score = -negamax_pvs(b, depth - 1, -beta, -alpha, ply + 1, true);
        } else {
            // Late Move Reductions (LMR) for quiet non-checking late moves
            int red = 0;
            bool is_quiet = !types::move_is_capture(mv) && !types::move_is_promo(mv);
            if (legal_moves >= 4 && depth >= 3 && !in_chk && is_quiet) {
                if (!board::in_check(b, b.side)) {
                    red = (legal_moves >= 10 && depth >= 5) ? 2 : 1;
                }
            }

            // Principal Variation Search (PVS) zero-window scout
            score = -negamax_pvs(b, depth - 1 - red, -alpha - 1, -alpha, ply + 1, true);

            // Re-search at full depth if reduced search failed high
            if (score > alpha && red > 0) {
                score = -negamax_pvs(b, depth - 1, -alpha - 1, -alpha, ply + 1, true);
            }
            // Full-window re-search if scout failed high inside (alpha, beta)
            if (score > alpha && score < beta) {
                score = -negamax_pvs(b, depth - 1, -beta, -alpha, ply + 1, true);
            }
        }

        g_hash_ply--;
        board::unmake_move(b, mv, &u);

        if (score > best_score) {
            best_score = score;
            best_move = mv;
            if (is_root) {
                g_root_best = mv;
            }
        }

        if (score > alpha) {
            alpha = score;
        }

        if (alpha >= beta) {
            g_stats.cutoffs++;
            // Update killer moves and history heuristic on quiet beta cutoff
            if (!types::move_is_capture(mv) && !types::move_is_promo(mv)) {
                if (g_killers[ply * 2] != mv) {
                    g_killers[ply * 2 + 1] = g_killers[ply * 2];
                    g_killers[ply * 2] = mv;
                }
                int h_idx = (us << 12) | (types::move_from(mv) << 6) | types::move_to(mv);
                int h_val = g_history[h_idx] + depth * depth;
                if (h_val > 600000) h_val = 600000;
                g_history[h_idx] = h_val;
            }
            break;
        }
    }

    // Terminal checkmate / stalemate
    if (legal_moves == 0) {
        return in_chk ? (-types::MATE_SCORE + ply) : 0;
    }

    // Store in Transposition Table
    char flag = tt::TT_EXACT;
    if (best_score <= orig_alpha) {
        flag = tt::TT_UPPER;
    } else if (best_score >= beta) {
        flag = tt::TT_LOWER;
    }
    tt::tt_store(b.hash, depth, best_score, flag, best_move, ply);

    return best_score;
}

fn SearchStats search_position(Board* b, int max_depth) {
    reset_search_tables();

    g_hash_stack[0] = b.hash;
    g_hash_ply = 1;

    int prev_score = 0;

    // Iterative deepening with aspiration windows
    for (int d = 1; d <= max_depth; d++) {
        int alpha = -types::INF_SCORE;
        int beta  =  types::INF_SCORE;
        int delta = 50;

        if (d >= 4 && prev_score > -types::MATE_BOUND && prev_score < types::MATE_BOUND) {
            alpha = prev_score - delta;
            beta  = prev_score + delta;
        }

        int score = 0;
        while (true) {
            score = negamax_pvs(b, d, alpha, beta, 0, true);
            if (score <= alpha) {
                alpha = (alpha - delta < -types::INF_SCORE) ? -types::INF_SCORE : (alpha - delta);
                delta *= 2;
                if (delta > 2000) alpha = -types::INF_SCORE;
            } else if (score >= beta) {
                beta = (beta + delta > types::INF_SCORE) ? types::INF_SCORE : (beta + delta);
                delta *= 2;
                if (delta > 2000) beta = types::INF_SCORE;
            } else {
                break;
            }
        }

        prev_score = score;
        g_stats.best_move = g_root_best;
        g_stats.best_score = score;
        g_stats.depth_reached = d;
    }

    return g_stats;
}
