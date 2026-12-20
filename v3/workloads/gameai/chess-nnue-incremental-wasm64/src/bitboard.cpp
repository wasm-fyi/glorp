#include "bitboard.hpp"
#include "glorp_shim.h"

namespace chess {

static Bitboard g_knight_atk[64];
static Bitboard g_king_atk[64];
static Bitboard g_pawn_atk[COLOR_NB][64];
static uint64_t g_zob_piece[16][64];
static uint64_t g_zob_castle[16];
static uint64_t g_zob_ep[65];
static uint64_t g_zob_side;
static uint8_t  g_castle_mask[64];

void init_tables() {
    for (int sq = 0; sq < 64; sq++) {
        int f = file_of(sq), r = rank_of(sq);
        Bitboard kn = 0, kg = 0;
        const int kdf[8] = {-2, -1, 1, 2, 2, 1, -1, -2};
        const int kdr[8] = {-1, -2, -2, -1, 1, 2, 2, 1};
        for (int i = 0; i < 8; i++) {
            int nf = f + kdf[i], nr = r + kdr[i];
            if (nf >= 0 && nf < 8 && nr >= 0 && nr < 8) kn |= 1ULL << make_sq(nf, nr);
        }
        g_knight_atk[sq] = kn;

        for (int df = -1; df <= 1; df++) {
            for (int dr = -1; dr <= 1; dr++) {
                if (df == 0 && dr == 0) continue;
                int nf = f + df, nr = r + dr;
                if (nf >= 0 && nf < 8 && nr >= 0 && nr < 8) kg |= 1ULL << make_sq(nf, nr);
            }
        }
        g_king_atk[sq] = kg;

        Bitboard wp = 0, bp = 0;
        if (r < 7) {
            if (f > 0) wp |= 1ULL << make_sq(f - 1, r + 1);
            if (f < 7) wp |= 1ULL << make_sq(f + 1, r + 1);
        }
        if (r > 0) {
            if (f > 0) bp |= 1ULL << make_sq(f - 1, r - 1);
            if (f < 7) bp |= 1ULL << make_sq(f + 1, r - 1);
        }
        g_pawn_atk[WHITE][sq] = wp;
        g_pawn_atk[BLACK][sq] = bp;

        g_castle_mask[sq] = 0xF;
    }
    g_castle_mask[0]  &= ~CASTLE_WQ;
    g_castle_mask[4]  &= ~(CASTLE_WK | CASTLE_WQ);
    g_castle_mask[7]  &= ~CASTLE_WK;
    g_castle_mask[56] &= ~CASTLE_BQ;
    g_castle_mask[60] &= ~(CASTLE_BK | CASTLE_BQ);
    g_castle_mask[63] &= ~CASTLE_BK;

    uint64_t seed = 0x9E3779B97F4A7C15ULL;
    for (int p = 0; p < 16; p++) {
        for (int sq = 0; sq < 64; sq++) {
            g_zob_piece[p][sq] = glorp_splitmix64(&seed);
        }
    }
    for (int i = 0; i < 16; i++) g_zob_castle[i] = glorp_splitmix64(&seed);
    for (int i = 0; i < 65; i++) g_zob_ep[i] = glorp_splitmix64(&seed);
    g_zob_side = glorp_splitmix64(&seed);
}

Bitboard knight_attacks(int sq) { return g_knight_atk[sq]; }
Bitboard king_attacks(int sq) { return g_king_atk[sq]; }
Bitboard pawn_attacks(Color c, int sq) { return g_pawn_atk[c][sq]; }

Bitboard bishop_attacks(int sq, Bitboard occ) {
    Bitboard atk = 0;
    int f0 = file_of(sq), r0 = rank_of(sq);
    for (int f = f0 + 1, r = r0 + 1; f < 8 && r < 8; f++, r++) {
        Bitboard b = 1ULL << make_sq(f, r);
        atk |= b;
        if (occ & b) break;
    }
    for (int f = f0 - 1, r = r0 + 1; f >= 0 && r < 8; f--, r++) {
        Bitboard b = 1ULL << make_sq(f, r);
        atk |= b;
        if (occ & b) break;
    }
    for (int f = f0 + 1, r = r0 - 1; f < 8 && r >= 0; f++, r--) {
        Bitboard b = 1ULL << make_sq(f, r);
        atk |= b;
        if (occ & b) break;
    }
    for (int f = f0 - 1, r = r0 - 1; f >= 0 && r >= 0; f--, r--) {
        Bitboard b = 1ULL << make_sq(f, r);
        atk |= b;
        if (occ & b) break;
    }
    return atk;
}

Bitboard rook_attacks(int sq, Bitboard occ) {
    Bitboard atk = 0;
    int f0 = file_of(sq), r0 = rank_of(sq);
    for (int f = f0 + 1; f < 8; f++) {
        Bitboard b = 1ULL << make_sq(f, r0);
        atk |= b;
        if (occ & b) break;
    }
    for (int f = f0 - 1; f >= 0; f--) {
        Bitboard b = 1ULL << make_sq(f, r0);
        atk |= b;
        if (occ & b) break;
    }
    for (int r = r0 + 1; r < 8; r++) {
        Bitboard b = 1ULL << make_sq(f0, r);
        atk |= b;
        if (occ & b) break;
    }
    for (int r = r0 - 1; r >= 0; r--) {
        Bitboard b = 1ULL << make_sq(f0, r);
        atk |= b;
        if (occ & b) break;
    }
    return atk;
}

void Position::clear() {
    for (int i = 0; i < PT_NB; i++) by_type[i] = 0;
    for (int i = 0; i < COLOR_NB; i++) by_color[i] = 0;
    for (int i = 0; i < 64; i++) board[i] = NO_PIECE;
    side_to_move = WHITE;
    castling = 0;
    ep_sq = -1;
    halfmove = 0;
    hash = 0;
    king_sq[WHITE] = 4;
    king_sq[BLACK] = 60;
}

void Position::put_piece(Piece p, int sq) {
    Bitboard b = 1ULL << sq;
    board[sq] = p;
    by_type[type_of(p)] |= b;
    by_color[color_of(p)] |= b;
    if (type_of(p) == KING) king_sq[color_of(p)] = sq;
    hash ^= g_zob_piece[p][sq];
}

void Position::remove_piece(int sq) {
    Piece p = board[sq];
    Bitboard b = 1ULL << sq;
    board[sq] = NO_PIECE;
    by_type[type_of(p)] &= ~b;
    by_color[color_of(p)] &= ~b;
    hash ^= g_zob_piece[p][sq];
}

bool Position::set_fen(const char *fen) {
    clear();
    int r = 7, f = 0;
    const char *p = fen;
    while (*p && *p != ' ') {
        char c = *p++;
        if (c == '/') {
            r--;
            f = 0;
        } else if (c >= '1' && c <= '8') {
            f += (c - '0');
        } else {
            Piece pc = NO_PIECE;
            switch (c) {
                case 'P': pc = W_PAWN; break;
                case 'N': pc = W_KNIGHT; break;
                case 'B': pc = W_BISHOP; break;
                case 'R': pc = W_ROOK; break;
                case 'Q': pc = W_QUEEN; break;
                case 'K': pc = W_KING; break;
                case 'p': pc = B_PAWN; break;
                case 'n': pc = B_KNIGHT; break;
                case 'b': pc = B_BISHOP; break;
                case 'r': pc = B_ROOK; break;
                case 'q': pc = B_QUEEN; break;
                case 'k': pc = B_KING; break;
                default: return false;
            }
            if (r >= 0 && r < 8 && f >= 0 && f < 8) {
                put_piece(pc, make_sq(f, r));
            }
            f++;
        }
    }
    if (*p == ' ') p++;
    side_to_move = (*p == 'b') ? BLACK : WHITE;
    if (side_to_move == BLACK) hash ^= g_zob_side;
    while (*p && *p != ' ') p++;
    if (*p == ' ') p++;

    while (*p && *p != ' ') {
        switch (*p++) {
            case 'K': castling |= CASTLE_WK; break;
            case 'Q': castling |= CASTLE_WQ; break;
            case 'k': castling |= CASTLE_BK; break;
            case 'q': castling |= CASTLE_BQ; break;
            default: break;
        }
    }
    hash ^= g_zob_castle[castling];

    if (*p == ' ') p++;
    if (*p >= 'a' && *p <= 'h' && p[1] >= '1' && p[1] <= '8') {
        ep_sq = static_cast<int8_t>(make_sq(p[0] - 'a', p[1] - '1'));
        hash ^= g_zob_ep[ep_sq];
    } else {
        ep_sq = -1;
        hash ^= g_zob_ep[64];
    }
    return true;
}

bool Position::is_square_attacked(int sq, Color by) const {
    if (pawn_attacks(~by, sq) & pieces(by, PAWN)) return true;
    if (knight_attacks(sq) & pieces(by, KNIGHT)) return true;
    if (king_attacks(sq) & pieces(by, KING)) return true;
    Bitboard o = occ();
    Bitboard diag = pieces(by, BISHOP) | pieces(by, QUEEN);
    if (diag && (bishop_attacks(sq, o) & diag)) return true;
    Bitboard orth = pieces(by, ROOK) | pieces(by, QUEEN);
    if (orth && (rook_attacks(sq, o) & orth)) return true;
    return false;
}

bool Position::do_move(Move m, UndoState &st) {
    st.hash = hash;
    st.castling = castling;
    st.ep_sq = ep_sq;
    st.halfmove = halfmove;
    st.captured = NO_PIECE;

    int from = move_from(m);
    int to = move_to(m);
    MoveFlag fl = move_flag(m);
    Color us = side_to_move;
    Color them = ~us;
    Piece moved = board[from];
    PieceType pt = type_of(moved);

    // Clear old ep and castling hash contributions
    hash ^= g_zob_ep[ep_sq >= 0 ? ep_sq : 64];
    hash ^= g_zob_castle[castling];
    ep_sq = -1;

    DirtyPiece &dp = st.dirty;
    dp.dirty_num = 1;
    dp.piece[0] = moved;
    dp.from[0] = static_cast<int8_t>(from);
    dp.to[0] = static_cast<int8_t>(to);

    if (fl == FLAG_EP) {
        int cap_sq = (us == WHITE) ? (to - 8) : (to + 8);
        Piece cap = board[cap_sq];
        st.captured = cap;
        remove_piece(cap_sq);
        remove_piece(from);
        put_piece(moved, to);
        dp.dirty_num = 2;
        dp.piece[1] = cap;
        dp.from[1] = static_cast<int8_t>(cap_sq);
        dp.to[1] = -1;
        halfmove = 0;
    } else if (fl == FLAG_CASTLE) {
        remove_piece(from);
        put_piece(moved, to);
        int rfrom, rto;
        if (to > from) { // Kingside
            rfrom = from + 3;
            rto = from + 1;
        } else { // Queenside
            rfrom = from - 4;
            rto = from - 1;
        }
        Piece rook = board[rfrom];
        remove_piece(rfrom);
        put_piece(rook, rto);
        dp.dirty_num = 2;
        dp.piece[1] = rook;
        dp.from[1] = static_cast<int8_t>(rfrom);
        dp.to[1] = static_cast<int8_t>(rto);
        halfmove++;
    } else {
        Piece cap = board[to];
        if (cap != NO_PIECE) {
            st.captured = cap;
            remove_piece(to);
            dp.piece[dp.dirty_num] = cap;
            dp.from[dp.dirty_num] = static_cast<int8_t>(to);
            dp.to[dp.dirty_num] = -1;
            dp.dirty_num++;
            halfmove = 0;
        } else if (pt == PAWN) {
            halfmove = 0;
        } else {
            halfmove++;
        }
        remove_piece(from);
        if (fl == FLAG_PROMO) {
            Piece promo_p = make_piece(us, move_promo(m));
            put_piece(promo_p, to);
            // Pawn removed from `from`, promoted piece added at `to`
            dp.to[0] = -1;
            dp.piece[dp.dirty_num] = promo_p;
            dp.from[dp.dirty_num] = -1;
            dp.to[dp.dirty_num] = static_cast<int8_t>(to);
            dp.dirty_num++;
        } else {
            put_piece(moved, to);
            if (pt == PAWN && ((to - from) == 16 || (from - to) == 16)) {
                ep_sq = static_cast<int8_t>((from + to) >> 1);
            }
        }
    }

    castling &= g_castle_mask[from] & g_castle_mask[to];
    hash ^= g_zob_castle[castling];
    hash ^= g_zob_ep[ep_sq >= 0 ? ep_sq : 64];
    side_to_move = them;
    hash ^= g_zob_side;

    // Legality check: our king must not be in check
    if (is_square_attacked(king_sq[us], them)) {
        undo_move(m, st);
        return false;
    }
    return true;
}

void Position::undo_move(Move m, const UndoState &st) {
    Color them = side_to_move;
    Color us = ~them;
    side_to_move = us;

    int from = move_from(m);
    int to = move_to(m);
    MoveFlag fl = move_flag(m);

    if (fl == FLAG_EP) {
        Piece moved = board[to];
        int cap_sq = (us == WHITE) ? (to - 8) : (to + 8);
        remove_piece(to);
        put_piece(moved, from);
        put_piece(st.captured, cap_sq);
    } else if (fl == FLAG_CASTLE) {
        Piece moved = board[to];
        remove_piece(to);
        put_piece(moved, from);
        int rfrom = (to > from) ? (from + 3) : (from - 4);
        int rto   = (to > from) ? (from + 1) : (from - 1);
        Piece rook = board[rto];
        remove_piece(rto);
        put_piece(rook, rfrom);
    } else if (fl == FLAG_PROMO) {
        remove_piece(to);
        put_piece(make_piece(us, PAWN), from);
        if (st.captured != NO_PIECE) put_piece(st.captured, to);
    } else {
        Piece moved = board[to];
        remove_piece(to);
        put_piece(moved, from);
        if (st.captured != NO_PIECE) put_piece(st.captured, to);
    }

    castling = st.castling;
    ep_sq = st.ep_sq;
    halfmove = st.halfmove;
    hash = st.hash;
}

void Position::do_null_move(UndoState &st) {
    st.hash = hash;
    st.castling = castling;
    st.ep_sq = ep_sq;
    st.halfmove = halfmove;
    st.captured = NO_PIECE;
    st.dirty.dirty_num = 0;

    hash ^= g_zob_ep[ep_sq >= 0 ? ep_sq : 64];
    ep_sq = -1;
    hash ^= g_zob_ep[64];
    side_to_move = ~side_to_move;
    hash ^= g_zob_side;
}

void Position::undo_null_move(const UndoState &st) {
    side_to_move = ~side_to_move;
    ep_sq = st.ep_sq;
    castling = st.castling;
    halfmove = st.halfmove;
    hash = st.hash;
}

void Position::gen_pseudo_legal(MoveList &list, bool captures_only) const {
    list.count = 0;
    Color us = side_to_move;
    Color them = ~us;
    Bitboard us_bb = by_color[us];
    Bitboard them_bb = by_color[them];
    Bitboard all = us_bb | them_bb;
    Bitboard target_mask = captures_only ? them_bb : ~us_bb;

    // 1. Pawns
    Bitboard pawns = pieces(us, PAWN);
    int up = (us == WHITE) ? 8 : -8;
    int start_rank = (us == WHITE) ? 1 : 6;
    int promo_rank = (us == WHITE) ? 6 : 1;

    Bitboard pbb = pawns;
    while (pbb) {
        int sq = pop_lsb(pbb);
        int r = rank_of(sq);
        int fwd = sq + up;
        if (!captures_only && !(all & (1ULL << fwd))) {
            if (r == promo_rank) {
                list.push(make_move(sq, fwd, FLAG_PROMO, QUEEN));
                list.push(make_move(sq, fwd, FLAG_PROMO, KNIGHT));
                list.push(make_move(sq, fwd, FLAG_PROMO, ROOK));
                list.push(make_move(sq, fwd, FLAG_PROMO, BISHOP));
            } else {
                list.push(make_move(sq, fwd));
                if (r == start_rank) {
                    int fwd2 = fwd + up;
                    if (!(all & (1ULL << fwd2))) {
                        list.push(make_move(sq, fwd2));
                    }
                }
            }
        } else if (captures_only && r == promo_rank && !(all & (1ULL << fwd))) {
            list.push(make_move(sq, fwd, FLAG_PROMO, QUEEN));
        }

        Bitboard caps = pawn_attacks(us, sq) & them_bb;
        while (caps) {
            int to = pop_lsb(caps);
            if (r == promo_rank) {
                list.push(make_move(sq, to, FLAG_PROMO, QUEEN));
                list.push(make_move(sq, to, FLAG_PROMO, KNIGHT));
                list.push(make_move(sq, to, FLAG_PROMO, ROOK));
                list.push(make_move(sq, to, FLAG_PROMO, BISHOP));
            } else {
                list.push(make_move(sq, to));
            }
        }
        if (ep_sq >= 0 && (pawn_attacks(us, sq) & (1ULL << ep_sq))) {
            list.push(make_move(sq, ep_sq, FLAG_EP));
        }
    }

    // 2. Knights
    Bitboard kn = pieces(us, KNIGHT);
    while (kn) {
        int sq = pop_lsb(kn);
        Bitboard atk = knight_attacks(sq) & target_mask;
        while (atk) list.push(make_move(sq, pop_lsb(atk)));
    }

    // 3. Bishops
    Bitboard bi = pieces(us, BISHOP);
    while (bi) {
        int sq = pop_lsb(bi);
        Bitboard atk = bishop_attacks(sq, all) & target_mask;
        while (atk) list.push(make_move(sq, pop_lsb(atk)));
    }

    // 4. Rooks
    Bitboard rk = pieces(us, ROOK);
    while (rk) {
        int sq = pop_lsb(rk);
        Bitboard atk = rook_attacks(sq, all) & target_mask;
        while (atk) list.push(make_move(sq, pop_lsb(atk)));
    }

    // 5. Queens
    Bitboard qn = pieces(us, QUEEN);
    while (qn) {
        int sq = pop_lsb(qn);
        Bitboard atk = queen_attacks(sq, all) & target_mask;
        while (atk) list.push(make_move(sq, pop_lsb(atk)));
    }

    // 6. King + Castling
    int ksq = king_sq[us];
    Bitboard kat = king_attacks(ksq) & target_mask;
    while (kat) list.push(make_move(ksq, pop_lsb(kat)));

    if (!captures_only) {
        if (us == WHITE && ksq == 4) {
            if ((castling & CASTLE_WK) && !(all & ((1ULL << 5) | (1ULL << 6))) &&
                !is_square_attacked(4, BLACK) && !is_square_attacked(5, BLACK) && !is_square_attacked(6, BLACK)) {
                list.push(make_move(4, 6, FLAG_CASTLE));
            }
            if ((castling & CASTLE_WQ) && !(all & ((1ULL << 1) | (1ULL << 2) | (1ULL << 3))) &&
                !is_square_attacked(4, BLACK) && !is_square_attacked(3, BLACK) && !is_square_attacked(2, BLACK)) {
                list.push(make_move(4, 2, FLAG_CASTLE));
            }
        } else if (us == BLACK && ksq == 60) {
            if ((castling & CASTLE_BK) && !(all & ((1ULL << 61) | (1ULL << 62))) &&
                !is_square_attacked(60, WHITE) && !is_square_attacked(61, WHITE) && !is_square_attacked(62, WHITE)) {
                list.push(make_move(60, 62, FLAG_CASTLE));
            }
            if ((castling & CASTLE_BQ) && !(all & ((1ULL << 57) | (1ULL << 58) | (1ULL << 59))) &&
                !is_square_attacked(60, WHITE) && !is_square_attacked(59, WHITE) && !is_square_attacked(58, WHITE)) {
                list.push(make_move(60, 58, FLAG_CASTLE));
            }
        }
    }
}

int Position::gen_legal(MoveList &list, bool captures_only) {
    MoveList pseudo;
    gen_pseudo_legal(pseudo, captures_only);
    list.count = 0;
    UndoState st;
    for (int i = 0; i < pseudo.count; i++) {
        if (do_move(pseudo.moves[i], st)) {
            undo_move(pseudo.moves[i], st);
            list.push(pseudo.moves[i]);
        }
    }
    return list.count;
}

} // namespace chess
