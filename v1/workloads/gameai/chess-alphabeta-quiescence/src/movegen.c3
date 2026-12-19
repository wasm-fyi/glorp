module movegen;
import types;
import attacks;
import board;

const int[7] MVV_VALUE = { 100, 320, 330, 500, 900, 20000, 0 };

fn void push_move(MoveList* list, uint mv) @inline {
    list.moves[list.count++] = mv;
}

fn void push_promotions(MoveList* list, int from, int to, int pawn_pc, int cap, int side, uint flags) @inline {
    int base = side * 6;
    push_move(list, types::encode_move(from, to, pawn_pc, cap, base + types::QUEEN,  flags));
    push_move(list, types::encode_move(from, to, pawn_pc, cap, base + types::ROOK,   flags));
    push_move(list, types::encode_move(from, to, pawn_pc, cap, base + types::BISHOP, flags));
    push_move(list, types::encode_move(from, to, pawn_pc, cap, base + types::KNIGHT, flags));
}

fn void gen_all_moves(Board* b, MoveList* list) {
    list.count = 0;

    int us   = b.side;
    int them = us ^ 1;
    int base = us * 6;

    ulong occ   = b.occ[types::BOTH];
    ulong empty = ~occ;
    ulong enemy = b.occ[them];
    ulong not_us = ~b.occ[us];

    // 1. Pawns
    int pawn_pc = base + types::PAWN;
    ulong pawns = b.pieces[pawn_pc];

    if (us == types::WHITE) {
        // Single pushes
        ulong single = (pawns << 8) & empty;
        ulong promos = single & types::RANK_8;
        ulong quiet  = single & ~types::RANK_8;
        while (quiet != 0) {
            int to = types::pop_lsb(&quiet);
            push_move(list, types::encode_move(to - 8, to, types::WP, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
        while (promos != 0) {
            int to = types::pop_lsb(&promos);
            push_promotions(list, to - 8, to, types::WP, types::NO_PIECE, types::WHITE, types::FLAG_QUIET);
        }

        // Double pushes (from rank 2 -> rank 4)
        ulong dbl = ((single & types::RANK_3) << 8) & empty;
        while (dbl != 0) {
            int to = types::pop_lsb(&dbl);
            push_move(list, types::encode_move(to - 16, to, types::WP, types::NO_PIECE, types::NO_PIECE, types::FLAG_DOUBLE_PUSH));
        }

        // Left captures (+7)
        ulong cap_l = ((pawns & types::NOT_FILE_A) << 7) & enemy;
        ulong cap_lp = cap_l & types::RANK_8;
        ulong cap_ln = cap_l & ~types::RANK_8;
        while (cap_ln != 0) {
            int to = types::pop_lsb(&cap_ln);
            push_move(list, types::encode_move(to - 7, to, types::WP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_lp != 0) {
            int to = types::pop_lsb(&cap_lp);
            push_promotions(list, to - 7, to, types::WP, (int)b.mailbox[to], types::WHITE, types::FLAG_CAPTURE);
        }

        // Right captures (+9)
        ulong cap_r = ((pawns & types::NOT_FILE_H) << 9) & enemy;
        ulong cap_rp = cap_r & types::RANK_8;
        ulong cap_rn = cap_r & ~types::RANK_8;
        while (cap_rn != 0) {
            int to = types::pop_lsb(&cap_rn);
            push_move(list, types::encode_move(to - 9, to, types::WP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_rp != 0) {
            int to = types::pop_lsb(&cap_rp);
            push_promotions(list, to - 9, to, types::WP, (int)b.mailbox[to], types::WHITE, types::FLAG_CAPTURE);
        }

        // En passant
        if (b.ep_sq != types::NO_SQ) {
            ulong ep_pawns = attacks::pawn_attacks(types::BLACK, b.ep_sq) & pawns;
            while (ep_pawns != 0) {
                int from = types::pop_lsb(&ep_pawns);
                push_move(list, types::encode_move(from, b.ep_sq, types::WP, types::BP, types::NO_PIECE, types::FLAG_CAPTURE | types::FLAG_EP));
            }
        }
    } else {
        // Black single pushes
        ulong single = (pawns >> 8) & empty;
        ulong promos = single & types::RANK_1;
        ulong quiet  = single & ~types::RANK_1;
        while (quiet != 0) {
            int to = types::pop_lsb(&quiet);
            push_move(list, types::encode_move(to + 8, to, types::BP, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
        while (promos != 0) {
            int to = types::pop_lsb(&promos);
            push_promotions(list, to + 8, to, types::BP, types::NO_PIECE, types::BLACK, types::FLAG_QUIET);
        }

        // Double pushes (from rank 7 -> rank 5)
        ulong dbl = ((single & types::RANK_6) >> 8) & empty;
        while (dbl != 0) {
            int to = types::pop_lsb(&dbl);
            push_move(list, types::encode_move(to + 16, to, types::BP, types::NO_PIECE, types::NO_PIECE, types::FLAG_DOUBLE_PUSH));
        }

        // West captures (-9)
        ulong cap_l = ((pawns & types::NOT_FILE_A) >> 9) & enemy;
        ulong cap_lp = cap_l & types::RANK_1;
        ulong cap_ln = cap_l & ~types::RANK_1;
        while (cap_ln != 0) {
            int to = types::pop_lsb(&cap_ln);
            push_move(list, types::encode_move(to + 9, to, types::BP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_lp != 0) {
            int to = types::pop_lsb(&cap_lp);
            push_promotions(list, to + 9, to, types::BP, (int)b.mailbox[to], types::BLACK, types::FLAG_CAPTURE);
        }

        // East captures (-7)
        ulong cap_r = ((pawns & types::NOT_FILE_H) >> 7) & enemy;
        ulong cap_rp = cap_r & types::RANK_1;
        ulong cap_rn = cap_r & ~types::RANK_1;
        while (cap_rn != 0) {
            int to = types::pop_lsb(&cap_rn);
            push_move(list, types::encode_move(to + 7, to, types::BP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_rp != 0) {
            int to = types::pop_lsb(&cap_rp);
            push_promotions(list, to + 7, to, types::BP, (int)b.mailbox[to], types::BLACK, types::FLAG_CAPTURE);
        }

        // En passant
        if (b.ep_sq != types::NO_SQ) {
            ulong ep_pawns = attacks::pawn_attacks(types::WHITE, b.ep_sq) & pawns;
            while (ep_pawns != 0) {
                int from = types::pop_lsb(&ep_pawns);
                push_move(list, types::encode_move(from, b.ep_sq, types::BP, types::WP, types::NO_PIECE, types::FLAG_CAPTURE | types::FLAG_EP));
            }
        }
    }

    // 2. Knights
    int knight_pc = base + types::KNIGHT;
    ulong knights = b.pieces[knight_pc];
    while (knights != 0) {
        int from = types::pop_lsb(&knights);
        ulong atk = attacks::g_knight_attacks[from] & not_us;
        ulong caps = atk & enemy;
        ulong quiets = atk & empty;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, knight_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (quiets != 0) {
            int to = types::pop_lsb(&quiets);
            push_move(list, types::encode_move(from, to, knight_pc, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
    }

    // 3. Bishops
    int bishop_pc = base + types::BISHOP;
    ulong bishops = b.pieces[bishop_pc];
    while (bishops != 0) {
        int from = types::pop_lsb(&bishops);
        ulong atk = attacks::bishop_attacks(from, occ) & not_us;
        ulong caps = atk & enemy;
        ulong quiets = atk & empty;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, bishop_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (quiets != 0) {
            int to = types::pop_lsb(&quiets);
            push_move(list, types::encode_move(from, to, bishop_pc, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
    }

    // 4. Rooks
    int rook_pc = base + types::ROOK;
    ulong rooks = b.pieces[rook_pc];
    while (rooks != 0) {
        int from = types::pop_lsb(&rooks);
        ulong atk = attacks::rook_attacks(from, occ) & not_us;
        ulong caps = atk & enemy;
        ulong quiets = atk & empty;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, rook_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (quiets != 0) {
            int to = types::pop_lsb(&quiets);
            push_move(list, types::encode_move(from, to, rook_pc, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
    }

    // 5. Queens
    int queen_pc = base + types::QUEEN;
    ulong queens = b.pieces[queen_pc];
    while (queens != 0) {
        int from = types::pop_lsb(&queens);
        ulong atk = attacks::queen_attacks(from, occ) & not_us;
        ulong caps = atk & enemy;
        ulong quiets = atk & empty;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, queen_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (quiets != 0) {
            int to = types::pop_lsb(&quiets);
            push_move(list, types::encode_move(from, to, queen_pc, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }
    }

    // 6. King + Castling
    int king_pc = base + types::KING;
    ulong king_bb = b.pieces[king_pc];
    if (king_bb != 0) {
        int from = types::lsb_index(king_bb);
        ulong atk = attacks::g_king_attacks[from] & not_us;
        ulong caps = atk & enemy;
        ulong quiets = atk & empty;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, king_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (quiets != 0) {
            int to = types::pop_lsb(&quiets);
            push_move(list, types::encode_move(from, to, king_pc, types::NO_PIECE, types::NO_PIECE, types::FLAG_QUIET));
        }

        // Castling
        if (us == types::WHITE) {
            if ((b.castling & types::CASTLE_WK) != 0) {
                if ((occ & (((ulong)1 << 5) | ((ulong)1 << 6))) == 0) {
                    if (!board::is_square_attacked(b, types::SQ_E1, types::BLACK)
                     && !board::is_square_attacked(b, types::SQ_F1, types::BLACK)
                     && !board::is_square_attacked(b, types::SQ_G1, types::BLACK)) {
                        push_move(list, types::encode_move(types::SQ_E1, types::SQ_G1, types::WK, types::NO_PIECE, types::NO_PIECE, types::FLAG_CASTLE));
                    }
                }
            }
            if ((b.castling & types::CASTLE_WQ) != 0) {
                if ((occ & (((ulong)1 << 1) | ((ulong)1 << 2) | ((ulong)1 << 3))) == 0) {
                    if (!board::is_square_attacked(b, types::SQ_E1, types::BLACK)
                     && !board::is_square_attacked(b, types::SQ_D1, types::BLACK)
                     && !board::is_square_attacked(b, types::SQ_C1, types::BLACK)) {
                        push_move(list, types::encode_move(types::SQ_E1, types::SQ_C1, types::WK, types::NO_PIECE, types::NO_PIECE, types::FLAG_CASTLE));
                    }
                }
            }
        } else {
            if ((b.castling & types::CASTLE_BK) != 0) {
                if ((occ & (((ulong)1 << 61) | ((ulong)1 << 62))) == 0) {
                    if (!board::is_square_attacked(b, types::SQ_E8, types::WHITE)
                     && !board::is_square_attacked(b, types::SQ_F8, types::WHITE)
                     && !board::is_square_attacked(b, types::SQ_G8, types::WHITE)) {
                        push_move(list, types::encode_move(types::SQ_E8, types::SQ_G8, types::BK, types::NO_PIECE, types::NO_PIECE, types::FLAG_CASTLE));
                    }
                }
            }
            if ((b.castling & types::CASTLE_BQ) != 0) {
                if ((occ & (((ulong)1 << 57) | ((ulong)1 << 58) | ((ulong)1 << 59))) == 0) {
                    if (!board::is_square_attacked(b, types::SQ_E8, types::WHITE)
                     && !board::is_square_attacked(b, types::SQ_D8, types::WHITE)
                     && !board::is_square_attacked(b, types::SQ_C8, types::WHITE)) {
                        push_move(list, types::encode_move(types::SQ_E8, types::SQ_C8, types::BK, types::NO_PIECE, types::NO_PIECE, types::FLAG_CASTLE));
                    }
                }
            }
        }
    }
}

// Generate captures (including en passant and capture-promotions) + quiet queen promotions for quiescence search
fn void gen_captures(Board* b, MoveList* list) {
    list.count = 0;

    int us   = b.side;
    int them = us ^ 1;
    int base = us * 6;

    ulong occ   = b.occ[types::BOTH];
    ulong empty = ~occ;
    ulong enemy = b.occ[them];

    // 1. Pawns (captures + queen promotions)
    int pawn_pc = base + types::PAWN;
    ulong pawns = b.pieces[pawn_pc];

    if (us == types::WHITE) {
        // Quiet queen promotions
        ulong qpromos = ((pawns << 8) & empty) & types::RANK_8;
        while (qpromos != 0) {
            int to = types::pop_lsb(&qpromos);
            push_move(list, types::encode_move(to - 8, to, types::WP, types::NO_PIECE, types::WQ, types::FLAG_QUIET));
        }

        // Left captures (+7)
        ulong cap_l = ((pawns & types::NOT_FILE_A) << 7) & enemy;
        ulong cap_lp = cap_l & types::RANK_8;
        ulong cap_ln = cap_l & ~types::RANK_8;
        while (cap_ln != 0) {
            int to = types::pop_lsb(&cap_ln);
            push_move(list, types::encode_move(to - 7, to, types::WP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_lp != 0) {
            int to = types::pop_lsb(&cap_lp);
            push_move(list, types::encode_move(to - 7, to, types::WP, (int)b.mailbox[to], types::WQ, types::FLAG_CAPTURE));
        }

        // Right captures (+9)
        ulong cap_r = ((pawns & types::NOT_FILE_H) << 9) & enemy;
        ulong cap_rp = cap_r & types::RANK_8;
        ulong cap_rn = cap_r & ~types::RANK_8;
        while (cap_rn != 0) {
            int to = types::pop_lsb(&cap_rn);
            push_move(list, types::encode_move(to - 9, to, types::WP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_rp != 0) {
            int to = types::pop_lsb(&cap_rp);
            push_move(list, types::encode_move(to - 9, to, types::WP, (int)b.mailbox[to], types::WQ, types::FLAG_CAPTURE));
        }

        // En passant
        if (b.ep_sq != types::NO_SQ) {
            ulong ep_pawns = attacks::pawn_attacks(types::BLACK, b.ep_sq) & pawns;
            while (ep_pawns != 0) {
                int from = types::pop_lsb(&ep_pawns);
                push_move(list, types::encode_move(from, b.ep_sq, types::WP, types::BP, types::NO_PIECE, types::FLAG_CAPTURE | types::FLAG_EP));
            }
        }
    } else {
        ulong qpromos = ((pawns >> 8) & empty) & types::RANK_1;
        while (qpromos != 0) {
            int to = types::pop_lsb(&qpromos);
            push_move(list, types::encode_move(to + 8, to, types::BP, types::NO_PIECE, types::BQ, types::FLAG_QUIET));
        }

        ulong cap_l = ((pawns & types::NOT_FILE_A) >> 9) & enemy;
        ulong cap_lp = cap_l & types::RANK_1;
        ulong cap_ln = cap_l & ~types::RANK_1;
        while (cap_ln != 0) {
            int to = types::pop_lsb(&cap_ln);
            push_move(list, types::encode_move(to + 9, to, types::BP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_lp != 0) {
            int to = types::pop_lsb(&cap_lp);
            push_move(list, types::encode_move(to + 9, to, types::BP, (int)b.mailbox[to], types::BQ, types::FLAG_CAPTURE));
        }

        ulong cap_r = ((pawns & types::NOT_FILE_H) >> 7) & enemy;
        ulong cap_rp = cap_r & types::RANK_1;
        ulong cap_rn = cap_r & ~types::RANK_1;
        while (cap_rn != 0) {
            int to = types::pop_lsb(&cap_rn);
            push_move(list, types::encode_move(to + 7, to, types::BP, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
        while (cap_rp != 0) {
            int to = types::pop_lsb(&cap_rp);
            push_move(list, types::encode_move(to + 7, to, types::BP, (int)b.mailbox[to], types::BQ, types::FLAG_CAPTURE));
        }

        if (b.ep_sq != types::NO_SQ) {
            ulong ep_pawns = attacks::pawn_attacks(types::WHITE, b.ep_sq) & pawns;
            while (ep_pawns != 0) {
                int from = types::pop_lsb(&ep_pawns);
                push_move(list, types::encode_move(from, b.ep_sq, types::BP, types::WP, types::NO_PIECE, types::FLAG_CAPTURE | types::FLAG_EP));
            }
        }
    }

    // 2. Knights
    int knight_pc = base + types::KNIGHT;
    ulong knights = b.pieces[knight_pc];
    while (knights != 0) {
        int from = types::pop_lsb(&knights);
        ulong caps = attacks::g_knight_attacks[from] & enemy;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, knight_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
    }

    // 3. Bishops
    int bishop_pc = base + types::BISHOP;
    ulong bishops = b.pieces[bishop_pc];
    while (bishops != 0) {
        int from = types::pop_lsb(&bishops);
        ulong caps = attacks::bishop_attacks(from, occ) & enemy;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, bishop_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
    }

    // 4. Rooks
    int rook_pc = base + types::ROOK;
    ulong rooks = b.pieces[rook_pc];
    while (rooks != 0) {
        int from = types::pop_lsb(&rooks);
        ulong caps = attacks::rook_attacks(from, occ) & enemy;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, rook_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
    }

    // 5. Queens
    int queen_pc = base + types::QUEEN;
    ulong queens = b.pieces[queen_pc];
    while (queens != 0) {
        int from = types::pop_lsb(&queens);
        ulong caps = attacks::queen_attacks(from, occ) & enemy;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, queen_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
    }

    // 6. King
    int king_pc = base + types::KING;
    ulong king_bb = b.pieces[king_pc];
    if (king_bb != 0) {
        int from = types::lsb_index(king_bb);
        ulong caps = attacks::g_king_attacks[from] & enemy;
        while (caps != 0) {
            int to = types::pop_lsb(&caps);
            push_move(list, types::encode_move(from, to, king_pc, (int)b.mailbox[to], types::NO_PIECE, types::FLAG_CAPTURE));
        }
    }
}

fn void score_moves(MoveList* list, uint tt_move, uint k0, uint k1, int side, int* history) {
    int side_off = side << 12;
    for (int i = 0; i < list.count; i++) {
        uint mv = list.moves[i];
        if (mv == tt_move && tt_move != types::MOVE_NONE) {
            list.scores[i] = 2000000;
            continue;
        }
        int score = 0;
        if (types::move_is_capture(mv)) {
            int vic = types::piece_type(types::move_captured(mv));
            int atk = types::piece_type(types::move_piece(mv));
            score = 1000000 + MVV_VALUE[vic] * 10 - MVV_VALUE[atk];
            if (types::move_is_promo(mv)) {
                score += 50000 + MVV_VALUE[types::piece_type(types::move_promo(mv))];
            }
        } else if (types::move_is_promo(mv)) {
            int pt = types::piece_type(types::move_promo(mv));
            score = (pt == types::QUEEN) ? 950000 : (850000 + MVV_VALUE[pt]);
        } else if (mv == k0 && k0 != types::MOVE_NONE) {
            score = 800000;
        } else if (mv == k1 && k1 != types::MOVE_NONE) {
            score = 790000;
        } else {
            int from = types::move_from(mv);
            int to   = types::move_to(mv);
            score = history[side_off | (from << 6) | to];
        }
        list.scores[i] = score;
    }
}

fn void score_captures(MoveList* list) {
    for (int i = 0; i < list.count; i++) {
        uint mv = list.moves[i];
        int score = 0;
        if (types::move_is_capture(mv)) {
            int vic = types::piece_type(types::move_captured(mv));
            int atk = types::piece_type(types::move_piece(mv));
            score = 100000 + MVV_VALUE[vic] * 10 - MVV_VALUE[atk];
        }
        if (types::move_is_promo(mv)) {
            score += 90000;
        }
        list.scores[i] = score;
    }
}

fn uint pick_move(MoveList* list, int start_idx) @inline {
    int best_idx = start_idx;
    int best_score = list.scores[start_idx];
    for (int i = start_idx + 1; i < list.count; i++) {
        if (list.scores[i] > best_score) {
            best_score = list.scores[i];
            best_idx = i;
        }
    }
    if (best_idx != start_idx) {
        uint tmp_m = list.moves[start_idx];
        int  tmp_s = list.scores[start_idx];
        list.moves[start_idx]  = list.moves[best_idx];
        list.scores[start_idx] = list.scores[best_idx];
        list.moves[best_idx]   = tmp_m;
        list.scores[best_idx]  = tmp_s;
    }
    return list.moves[start_idx];
}
