#include "search.hpp"
#include "glorp_shim.h"

namespace search {

static constexpr int32_t MVV_VAL[chess::PT_NB] = { 0, 100, 320, 330, 500, 900, 20000 };

void Engine::init() {
    eval.init_network();
    tt = static_cast<TTEntry *>(glorp_calloc(TT_SIZE, sizeof(TTEntry)));
    clear_search_state();
}

void Engine::clear_search_state() {
    for (int i = 0; i < TT_SIZE; i++) tt[i].flag = TT_EMPTY;
    for (int p = 0; p < nnue::MAX_PLY; p++) {
        killers[p][0] = chess::MOVE_NONE;
        killers[p][1] = chess::MOVE_NONE;
    }
    for (int c = 0; c < 2; c++) {
        for (int a = 0; a < 64; a++) {
            for (int b = 0; b < 64; b++) {
                history[c][a][b] = 0;
                countermoves[c][a][b] = chess::MOVE_NONE;
            }
        }
    }
}

static inline int32_t score_to_tt(int32_t s, int ply) {
    if (s > MATE_SCORE - 128) return s + ply;
    if (s < -MATE_SCORE + 128) return s - ply;
    return s;
}

static inline int32_t score_from_tt(int32_t s, int ply) {
    if (s > MATE_SCORE - 128) return s - ply;
    if (s < -MATE_SCORE + 128) return s + ply;
    return s;
}

void Engine::score_moves(
    const chess::Position &pos,
    const chess::MoveList &list,
    int32_t *scores,
    chess::Move tt_move,
    int ply,
    chess::Move prev_move
) const {
    chess::Color us = pos.side_to_move;
    chess::Move cm = chess::MOVE_NONE;
    if (prev_move != chess::MOVE_NONE) {
        cm = countermoves[us][chess::move_from(prev_move)][chess::move_to(prev_move)];
    }

    for (int i = 0; i < list.count; i++) {
        chess::Move m = list.moves[i];
        if (m == tt_move) {
            scores[i] = 2000000;
            continue;
        }
        int from = chess::move_from(m);
        int to   = chess::move_to(m);
        chess::MoveFlag fl = chess::move_flag(m);
        chess::Piece cap = pos.board[to];
        if (cap != chess::NO_PIECE || fl == chess::FLAG_EP) {
            chess::PieceType victim = (fl == chess::FLAG_EP) ? chess::PAWN : chess::type_of(cap);
            chess::PieceType attacker = chess::type_of(pos.board[from]);
            scores[i] = 1000000 + MVV_VAL[victim] * 16 - MVV_VAL[attacker];
            if (fl == chess::FLAG_PROMO) scores[i] += MVV_VAL[chess::move_promo(m)] * 8;
        } else if (fl == chess::FLAG_PROMO) {
            scores[i] = 950000 + MVV_VAL[chess::move_promo(m)] * 8;
        } else if (m == killers[ply][0]) {
            scores[i] = 900000;
        } else if (m == killers[ply][1]) {
            scores[i] = 890000;
        } else if (m == cm) {
            scores[i] = 880000;
        } else {
            scores[i] = history[us][from][to];
        }
    }
}

static inline void pick_best_move(chess::MoveList &list, int32_t *scores, int idx) {
    int best = idx;
    int32_t best_sc = scores[idx];
    for (int j = idx + 1; j < list.count; j++) {
        if (scores[j] > best_sc) {
            best_sc = scores[j];
            best = j;
        }
    }
    if (best != idx) {
        chess::Move tm = list.moves[idx];
        list.moves[idx] = list.moves[best];
        list.moves[best] = tm;
        int32_t ts = scores[idx];
        scores[idx] = scores[best];
        scores[best] = ts;
    }
}

int32_t Engine::qsearch(chess::Position &pos, int ply, int32_t alpha, int32_t beta) {
    nodes++;
    qnodes++;
    if (ply >= nnue::MAX_PLY - 1) {
        return eval.evaluate(pos, ply);
    }

    int32_t stand_pat = eval.evaluate(pos, ply);
    if (stand_pat >= beta) {
        return beta;
    }
    if (stand_pat > alpha) {
        alpha = stand_pat;
    }

    // Periodically cross-check incremental HalfKP accumulator against fresh full rebuild
    if ((qnodes & 511ULL) == 17ULL) {
        eval.verify_incremental_exact(pos, ply);
    }

    chess::MoveList list;
    pos.gen_pseudo_legal(list, true);
    int32_t scores[256];
    score_moves(pos, list, scores, chess::MOVE_NONE, ply, chess::MOVE_NONE);

    chess::UndoState st;
    for (int i = 0; i < list.count; i++) {
        pick_best_move(list, scores, i);
        chess::Move m = list.moves[i];

        // Delta pruning
        chess::Piece cap = pos.board[chess::move_to(m)];
        int32_t gain = (cap != chess::NO_PIECE) ? MVV_VAL[chess::type_of(cap)] : 100;
        if (chess::move_flag(m) == chess::FLAG_PROMO) gain += 800;
        if (stand_pat + gain + 220 < alpha) {
            continue;
        }

        if (!pos.do_move(m, st)) continue;
        eval.push_delta(ply + 1, pos, st.dirty);
        int32_t sc = -qsearch(pos, ply + 1, -beta, -alpha);
        pos.undo_move(m, st);

        if (sc >= beta) {
            beta_cutoffs++;
            return beta;
        }
        if (sc > alpha) {
            alpha = sc;
        }
    }
    return alpha;
}

int32_t Engine::negamax(
    chess::Position &pos,
    int depth,
    int ply,
    int32_t alpha,
    int32_t beta,
    bool allow_null,
    chess::Move prev_move
) {
    if (ply >= nnue::MAX_PLY - 1) {
        return eval.evaluate(pos, ply);
    }

    bool in_chk = pos.in_check();
    if (in_chk) depth++; // Check extension

    if (depth <= 0) {
        return qsearch(pos, ply, alpha, beta);
    }

    nodes++;
    int32_t orig_alpha = alpha;
    bool is_pv = (beta - alpha > 1);

    // Transposition Table Probe
    TTEntry &tte = tt[pos.hash & TT_MASK];
    chess::Move tt_move = chess::MOVE_NONE;
    if (tte.flag != TT_EMPTY && tte.key == pos.hash) {
        tt_hits++;
        tt_move = tte.move;
        if (!is_pv && tte.depth >= depth) {
            int32_t tt_sc = score_from_tt(tte.score, ply);
            if (tte.flag == TT_EXACT) return tt_sc;
            if (tte.flag == TT_LOWER && tt_sc >= beta) return tt_sc;
            if (tte.flag == TT_UPPER && tt_sc <= alpha) return tt_sc;
        }
    }

    // Static NNUE evaluation for pruning decisions
    int32_t static_eval = 0;
    if (!in_chk && !is_pv) {
        static_eval = eval.evaluate(pos, ply);

        // Reverse Futility Pruning (static null move pruning)
        if (depth <= 3 && static_eval - 95 * depth >= beta) {
            return static_eval;
        }

        // Null-Move Pruning (when side-to-move has non-pawn material)
        chess::Bitboard non_pawns = pos.by_color[pos.side_to_move] &
            ~(pos.by_type[chess::PAWN] | pos.by_type[chess::KING]);
        if (allow_null && depth >= 3 && non_pawns && static_eval >= beta) {
            chess::UndoState nst;
            pos.do_null_move(nst);
            eval.push_null(ply + 1);
            int R = 2 + (depth >= 6 ? 1 : 0);
            int32_t nsc = -negamax(pos, depth - 1 - R, ply + 1, -beta, -beta + 1, false, chess::MOVE_NONE);
            pos.undo_null_move(nst);
            if (nsc >= beta) {
                beta_cutoffs++;
                return beta;
            }
        }
    }

    chess::MoveList list;
    pos.gen_pseudo_legal(list, false);
    int32_t scores[256];
    score_moves(pos, list, scores, tt_move, ply, prev_move);

    chess::Move best_move = chess::MOVE_NONE;
    int32_t best_score = -INF_SCORE;
    int legal_moves = 0;
    chess::UndoState st;

    for (int i = 0; i < list.count; i++) {
        pick_best_move(list, scores, i);
        chess::Move m = list.moves[i];

        bool is_cap_or_promo = (pos.board[chess::move_to(m)] != chess::NO_PIECE) ||
                               (chess::move_flag(m) == chess::FLAG_EP) ||
                               (chess::move_flag(m) == chess::FLAG_PROMO);

        if (!pos.do_move(m, st)) continue;
        legal_moves++;
        eval.push_delta(ply + 1, pos, st.dirty);

        int32_t sc;
        if (legal_moves == 1) {
            sc = -negamax(pos, depth - 1, ply + 1, -beta, -alpha, true, m);
        } else {
            // Late Move Reductions (LMR) for quiet late moves
            int reduction = 0;
            if (depth >= 3 && legal_moves >= 4 && !in_chk && !is_cap_or_promo) {
                reduction = 1 + (legal_moves >= 10 ? 1 : 0);
                if (reduction > depth - 2) reduction = depth - 2;
            }
            sc = -negamax(pos, depth - 1 - reduction, ply + 1, -alpha - 1, -alpha, true, m);
            if (sc > alpha && reduction > 0) {
                sc = -negamax(pos, depth - 1, ply + 1, -alpha - 1, -alpha, true, m);
            }
            if (sc > alpha && sc < beta) {
                sc = -negamax(pos, depth - 1, ply + 1, -beta, -alpha, true, m);
            }
        }
        pos.undo_move(m, st);

        if (sc > best_score) {
            best_score = sc;
            best_move = m;
            if (sc > alpha) {
                alpha = sc;
                if (alpha >= beta) {
                    beta_cutoffs++;
                    if (!is_cap_or_promo) {
                        if (killers[ply][0] != m) {
                            killers[ply][1] = killers[ply][0];
                            killers[ply][0] = m;
                        }
                        int bonus = depth * depth;
                        int32_t &h = history[pos.side_to_move][chess::move_from(m)][chess::move_to(m)];
                        h += bonus;
                        if (h > 600000) h >>= 1;
                        if (prev_move != chess::MOVE_NONE) {
                            countermoves[pos.side_to_move][chess::move_from(prev_move)][chess::move_to(prev_move)] = m;
                        }
                    }
                    break;
                }
            }
        }
    }

    if (legal_moves == 0) {
        return in_chk ? (-MATE_SCORE + ply) : 0;
    }

    // Store in Transposition Table (depth-preferred replacement)
    if (tte.flag == TT_EMPTY || tte.key == pos.hash || depth >= tte.depth) {
        tte.key = pos.hash;
        tte.move = best_move;
        tte.score = static_cast<int16_t>(score_to_tt(best_score, ply));
        tte.depth = static_cast<int8_t>(depth);
        if (best_score <= orig_alpha) tte.flag = TT_UPPER;
        else if (best_score >= beta)  tte.flag = TT_LOWER;
        else                          tte.flag = TT_EXACT;
    }

    return best_score;
}

int Engine::extract_pv(chess::Position &pos, chess::Move *out_pv, int max_len) {
    int len = 0;
    chess::UndoState undos[8];
    chess::Move played[8];

    while (len < max_len && len < 8) {
        const TTEntry &tte = tt[pos.hash & TT_MASK];
        if (tte.flag == TT_EMPTY || tte.key != pos.hash || tte.move == chess::MOVE_NONE) break;

        // Verify move is legal before applying
        chess::MoveList leg;
        pos.gen_legal(leg, false);
        bool ok = false;
        for (int i = 0; i < leg.count; i++) {
            if (leg.moves[i] == tte.move) {
                ok = true;
                break;
            }
        }
        if (!ok) break;
        if (!pos.do_move(tte.move, undos[len])) break;
        played[len] = tte.move;
        out_pv[len] = tte.move;
        len++;
    }

    for (int i = len - 1; i >= 0; i--) {
        pos.undo_move(played[i], undos[i]);
    }
    return len;
}

SearchResult Engine::search_position(chess::Position &pos, int max_depth) {
    eval.reset_for_position(pos);
    nodes = 0;
    qnodes = 0;
    tt_hits = 0;
    beta_cutoffs = 0;

    int32_t score = 0;
    chess::Move best = chess::MOVE_NONE;

    // Iterative Deepening with Aspiration Windows
    for (int d = 1; d <= max_depth; d++) {
        int32_t alpha = -INF_SCORE;
        int32_t beta  = INF_SCORE;
        int32_t delta = 45;
        if (d >= 3) {
            alpha = score - delta;
            beta  = score + delta;
        }
        while (true) {
            score = negamax(pos, d, 0, alpha, beta, true, chess::MOVE_NONE);
            if (score <= alpha) {
                alpha = (alpha - delta * 2 < -INF_SCORE) ? -INF_SCORE : (alpha - delta * 2);
                delta *= 2;
            } else if (score >= beta) {
                beta = (beta + delta * 2 > INF_SCORE) ? INF_SCORE : (beta + delta * 2);
                delta *= 2;
            } else {
                break;
            }
        }
        const TTEntry &root_tt = tt[pos.hash & TT_MASK];
        if (root_tt.flag != TT_EMPTY && root_tt.key == pos.hash && root_tt.move != chess::MOVE_NONE) {
            best = root_tt.move;
        }
    }

    SearchResult res{};
    res.best_move = best;
    res.score = score;
    res.nodes = nodes;
    res.qnodes = qnodes;
    res.tt_hits = tt_hits;
    res.beta_cutoffs = beta_cutoffs;
    res.pv_len = extract_pv(pos, res.pv, 8);
    return res;
}

} // namespace search
