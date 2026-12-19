#include "chess.h"
#include <wasm_simd128.h>

static uint64_t g_knight_att[64];
static uint64_t g_king_att[64];
static uint64_t g_pawn_att[2][64];
static uint64_t g_between_bb[64][64];
static uint64_t g_line_bb[64][64];

static inline int lsb(uint64_t x) { return __builtin_ctzll(x); }
static inline uint64_t pop_lsb(uint64_t *x) {
    int s = __builtin_ctzll(*x);
    *x &= *x - 1;
    return (uint64_t)s;
}

static inline uint64_t rook_attacks(int sq, uint64_t occ) {
    uint64_t att = 0;
    int r = sq >> 3, f = sq & 7;
    for (int rr = r + 1; rr <= 7; rr++) {
        uint64_t bit = 1ULL << (rr * 8 + f);
        att |= bit;
        if (occ & bit) break;
    }
    for (int rr = r - 1; rr >= 0; rr--) {
        uint64_t bit = 1ULL << (rr * 8 + f);
        att |= bit;
        if (occ & bit) break;
    }
    for (int ff = f + 1; ff <= 7; ff++) {
        uint64_t bit = 1ULL << (r * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    for (int ff = f - 1; ff >= 0; ff--) {
        uint64_t bit = 1ULL << (r * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    return att;
}

static inline uint64_t bishop_attacks(int sq, uint64_t occ) {
    uint64_t att = 0;
    int r = sq >> 3, f = sq & 7;
    for (int rr = r + 1, ff = f + 1; rr <= 7 && ff <= 7; rr++, ff++) {
        uint64_t bit = 1ULL << (rr * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    for (int rr = r + 1, ff = f - 1; rr <= 7 && ff >= 0; rr++, ff--) {
        uint64_t bit = 1ULL << (rr * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    for (int rr = r - 1, ff = f + 1; rr >= 0 && ff <= 7; rr--, ff++) {
        uint64_t bit = 1ULL << (rr * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    for (int rr = r - 1, ff = f - 1; rr >= 0 && ff >= 0; rr--, ff--) {
        uint64_t bit = 1ULL << (rr * 8 + ff);
        att |= bit;
        if (occ & bit) break;
    }
    return att;
}

void chess_init_tables(void) {
    static const int k_dr[8] = {-2,-2,-1,-1, 1, 1, 2, 2};
    static const int k_df[8] = {-1, 1,-2, 2,-2, 2,-1, 1};
    static const int king_dr[8] = {-1,-1,-1, 0, 0, 1, 1, 1};
    static const int king_df[8] = {-1, 0, 1,-1, 1,-1, 0, 1};

    for (int sq = 0; sq < 64; sq++) {
        int r = sq >> 3, f = sq & 7;
        uint64_t kn = 0, kg = 0, wp = 0, bp = 0;
        for (int i = 0; i < 8; i++) {
            int nr = r + k_dr[i], nf = f + k_df[i];
            if (nr >= 0 && nr <= 7 && nf >= 0 && nf <= 7) kn |= 1ULL << (nr * 8 + nf);
            int kr = r + king_dr[i], kf = f + king_df[i];
            if (kr >= 0 && kr <= 7 && kf >= 0 && kf <= 7) kg |= 1ULL << (kr * 8 + kf);
        }
        if (r + 1 <= 7) {
            if (f - 1 >= 0) wp |= 1ULL << ((r + 1) * 8 + (f - 1));
            if (f + 1 <= 7) wp |= 1ULL << ((r + 1) * 8 + (f + 1));
        }
        if (r - 1 >= 0) {
            if (f - 1 >= 0) bp |= 1ULL << ((r - 1) * 8 + (f - 1));
            if (f + 1 <= 7) bp |= 1ULL << ((r - 1) * 8 + (f + 1));
        }
        g_knight_att[sq] = kn;
        g_king_att[sq] = kg;
        g_pawn_att[WHITE][sq] = wp;
        g_pawn_att[BLACK][sq] = bp;
    }

    for (int a = 0; a < 64; a++) {
        for (int b = 0; b < 64; b++) {
            g_between_bb[a][b] = 0;
            g_line_bb[a][b] = 0;
            if (a == b) continue;
            int ar = a >> 3, af = a & 7;
            int br = b >> 3, bf = b & 7;
            int dr = br - ar, df = bf - af;
            int sdr = (dr > 0) - (dr < 0);
            int sdf = (df > 0) - (df < 0);
            int adr = dr < 0 ? -dr : dr;
            int adf = df < 0 ? -df : df;
            if (dr == 0 || df == 0 || adr == adf) {
                uint64_t bet = 0;
                int cr = ar + sdr, cf = af + sdf;
                while (cr != br || cf != bf) {
                    bet |= 1ULL << (cr * 8 + cf);
                    cr += sdr;
                    cf += sdf;
                }
                g_between_bb[a][b] = bet;
                uint64_t line = (1ULL << a) | (1ULL << b) | bet;
                cr = ar - sdr; cf = af - sdf;
                while (cr >= 0 && cr <= 7 && cf >= 0 && cf <= 7) {
                    line |= 1ULL << (cr * 8 + cf);
                    cr -= sdr; cf -= sdf;
                }
                cr = br + sdr; cf = bf + sdf;
                while (cr >= 0 && cr <= 7 && cf >= 0 && cf <= 7) {
                    line |= 1ULL << (cr * 8 + cf);
                    cr += sdr; cf += sdf;
                }
                g_line_bb[a][b] = line;
            }
        }
    }
}

bool chess_parse_fen(ChessBoard *b, const char *fen) {
    for (int i = 0; i < 12; i++) b->bb[i] = 0;
    for (int i = 0; i < 3; i++) b->occ[i] = 0;
    for (int i = 0; i < 64; i++) b->board[i] = NO_PIECE;
    b->side = WHITE;
    b->castle = 0;
    b->ep_sq = -1;

    const char *p = fen;
    int r = 7, f = 0;
    while (*p && *p != ' ') {
        char c = *p++;
        if (c == '/') {
            r--; f = 0;
        } else if (c >= '1' && c <= '8') {
            f += c - '0';
        } else {
            int pc = NO_PIECE;
            switch (c) {
                case 'P': pc = WP; break; case 'N': pc = WN; break;
                case 'B': pc = WB; break; case 'R': pc = WR; break;
                case 'Q': pc = WQ; break; case 'K': pc = WK; break;
                case 'p': pc = BP; break; case 'n': pc = BN; break;
                case 'b': pc = BB; break; case 'r': pc = BR; break;
                case 'q': pc = BQ; break; case 'k': pc = BK; break;
                default: return false;
            }
            int sq = r * 8 + f;
            b->board[sq] = (uint8_t)pc;
            b->bb[pc] |= 1ULL << sq;
            f++;
        }
    }
    if (*p == ' ') p++;
    b->side = (*p == 'b') ? BLACK : WHITE;
    while (*p && *p != ' ') p++;
    if (*p == ' ') p++;
    if (*p != '-') {
        while (*p && *p != ' ') {
            switch (*p++) {
                case 'K': b->castle |= CASTLE_WK; break;
                case 'Q': b->castle |= CASTLE_WQ; break;
                case 'k': b->castle |= CASTLE_BK; break;
                case 'q': b->castle |= CASTLE_BQ; break;
                default: break;
            }
        }
    } else {
        p++;
    }
    if (*p == ' ') p++;
    if (*p && *p != '-') {
        int ef = p[0] - 'a';
        int er = p[1] - '1';
        if (ef >= 0 && ef <= 7 && er >= 0 && er <= 7) b->ep_sq = er * 8 + ef;
    }

    // SIMD128 OR-reduction to build occ[WHITE] and occ[BLACK]
    v128_t w0 = wasm_v128_load(&b->bb[0]);
    v128_t w1 = wasm_v128_load(&b->bb[2]);
    v128_t w2 = wasm_v128_load(&b->bb[4]);
    v128_t wo = wasm_v128_or(wasm_v128_or(w0, w1), w2);
    b->occ[WHITE] = wasm_i64x2_extract_lane(wo, 0) | wasm_i64x2_extract_lane(wo, 1);

    v128_t b0 = wasm_v128_load(&b->bb[6]);
    v128_t b1 = wasm_v128_load(&b->bb[8]);
    v128_t b2 = wasm_v128_load(&b->bb[10]);
    v128_t bo = wasm_v128_or(wasm_v128_or(b0, b1), b2);
    b->occ[BLACK] = wasm_i64x2_extract_lane(bo, 0) | wasm_i64x2_extract_lane(bo, 1);
    b->occ[2] = b->occ[WHITE] | b->occ[BLACK];
    return true;
}

bool chess_is_square_attacked(const ChessBoard *b, int sq, int by_side) {
    int base = by_side * 6;
    if (g_pawn_att[by_side ^ 1][sq] & b->bb[base + 0]) return true;
    if (g_knight_att[sq] & b->bb[base + 1]) return true;
    if (g_king_att[sq] & b->bb[base + 5]) return true;

    uint64_t occ = b->occ[2];
    uint64_t diag_sliders = b->bb[base + 2] | b->bb[base + 4];
    if (diag_sliders && (bishop_attacks(sq, occ) & diag_sliders)) return true;

    uint64_t ortho_sliders = b->bb[base + 3] | b->bb[base + 4];
    if (ortho_sliders && (rook_attacks(sq, occ) & ortho_sliders)) return true;

    return false;
}

static inline uint64_t attackers_to(const ChessBoard *b, int sq, int by_side, uint64_t occ) {
    int base = by_side * 6;
    uint64_t att = 0;
    att |= g_pawn_att[by_side ^ 1][sq] & b->bb[base + 0];
    att |= g_knight_att[sq] & b->bb[base + 1];
    att |= g_king_att[sq] & b->bb[base + 5];
    att |= bishop_attacks(sq, occ) & (b->bb[base + 2] | b->bb[base + 4]);
    att |= rook_attacks(sq, occ) & (b->bb[base + 3] | b->bb[base + 4]);
    return att;
}

static inline void emit_pawn_promotions(MoveList *list, int from, int to, int pc, int flags) {
    int base = (pc == WP) ? WN : BN;
    list->moves[list->count++] = MK_MOVE(from, to, pc, base + 3, flags); // Q
    list->moves[list->count++] = MK_MOVE(from, to, pc, base + 2, flags); // R
    list->moves[list->count++] = MK_MOVE(from, to, pc, base + 1, flags); // B
    list->moves[list->count++] = MK_MOVE(from, to, pc, base + 0, flags); // N
}

int chess_gen_legal(const ChessBoard *b, MoveList *list) {
    list->count = 0;
    const int us = b->side;
    const int them = us ^ 1;
    const int us_base = us * 6;
    const int them_base = them * 6;
    const int ksq = lsb(b->bb[us_base + 5]);
    const uint64_t occ = b->occ[2];
    const uint64_t us_occ = b->occ[us];
    const uint64_t them_occ = b->occ[them];

    // Compute checkers & pinned masks
    uint64_t checkers = attackers_to(b, ksq, them, occ);
    int num_checkers = __builtin_popcountll(checkers);

    uint64_t pinned = 0;
    uint64_t pinners =
        (bishop_attacks(ksq, 0) & (b->bb[them_base + 2] | b->bb[them_base + 4])) |
        (rook_attacks(ksq, 0)   & (b->bb[them_base + 3] | b->bb[them_base + 4]));
    while (pinners) {
        int psq = (int)pop_lsb(&pinners);
        uint64_t bet = g_between_bb[ksq][psq] & occ;
        if (bet && (bet & (bet - 1)) == 0 && (bet & us_occ)) {
            pinned |= bet;
        }
    }

    // 1. King moves (must check destination not attacked when king is removed from occ)
    uint64_t occ_no_king = occ ^ (1ULL << ksq);
    uint64_t k_moves = g_king_att[ksq] & ~us_occ;
    while (k_moves) {
        int to = (int)pop_lsb(&k_moves);
        if (!attackers_to(b, to, them, occ_no_king)) {
            int fl = (them_occ & (1ULL << to)) ? FL_CAPTURE : 0;
            list->moves[list->count++] = MK_MOVE(ksq, to, us_base + 5, NO_PIECE, fl);
        }
    }

    // Castling (only when not in check)
    if (num_checkers == 0) {
        if (us == WHITE) {
            if ((b->castle & CASTLE_WK) && !(occ & ((1ULL << 5) | (1ULL << 6)))) {
                if (!chess_is_square_attacked(b, 5, BLACK) && !chess_is_square_attacked(b, 6, BLACK)) {
                    list->moves[list->count++] = MK_MOVE(4, 6, WK, NO_PIECE, FL_CASTLE);
                }
            }
            if ((b->castle & CASTLE_WQ) && !(occ & ((1ULL << 1) | (1ULL << 2) | (1ULL << 3)))) {
                if (!chess_is_square_attacked(b, 3, BLACK) && !chess_is_square_attacked(b, 2, BLACK)) {
                    list->moves[list->count++] = MK_MOVE(4, 2, WK, NO_PIECE, FL_CASTLE);
                }
            }
        } else {
            if ((b->castle & CASTLE_BK) && !(occ & ((1ULL << 61) | (1ULL << 62)))) {
                if (!chess_is_square_attacked(b, 61, WHITE) && !chess_is_square_attacked(b, 62, WHITE)) {
                    list->moves[list->count++] = MK_MOVE(60, 62, BK, NO_PIECE, FL_CASTLE);
                }
            }
            if ((b->castle & CASTLE_BQ) && !(occ & ((1ULL << 57) | (1ULL << 58) | (1ULL << 59)))) {
                if (!chess_is_square_attacked(b, 59, WHITE) && !chess_is_square_attacked(b, 58, WHITE)) {
                    list->moves[list->count++] = MK_MOVE(60, 58, BK, NO_PIECE, FL_CASTLE);
                }
            }
        }
    }

    // Double check: only king moves are legal
    if (num_checkers >= 2) {
        return list->count;
    }

    // Target mask for non-king pieces: all squares if no check, or checker + between squares
    uint64_t target_mask = ~us_occ;
    uint64_t push_target = ~occ;
    if (num_checkers == 1) {
        int csq = lsb(checkers);
        uint64_t ev = checkers | g_between_bb[ksq][csq];
        target_mask &= ev;
        push_target &= ev;
    }

    // 2. Pawns
    int pawn_pc = us_base + 0;
    uint64_t pawns = b->bb[pawn_pc];
    int push_dir = (us == WHITE) ? 8 : -8;
    int start_rank = (us == WHITE) ? 1 : 6;
    int promo_rank = (us == WHITE) ? 6 : 1;

    uint64_t p_it = pawns;
    while (p_it) {
        int from = (int)pop_lsb(&p_it);
        int r = from >> 3;
        uint64_t pin_line = (pinned & (1ULL << from)) ? g_line_bb[ksq][from] : ~0ULL;

        // Single & double pushes
        int to1 = from + push_dir;
        if (!(occ & (1ULL << to1))) {
            if ((1ULL << to1) & push_target & pin_line) {
                if (r == promo_rank) emit_pawn_promotions(list, from, to1, pawn_pc, 0);
                else list->moves[list->count++] = MK_MOVE(from, to1, pawn_pc, NO_PIECE, 0);
            }
            if (r == start_rank) {
                int to2 = to1 + push_dir;
                if (!(occ & (1ULL << to2)) && ((1ULL << to2) & push_target & pin_line)) {
                    list->moves[list->count++] = MK_MOVE(from, to2, pawn_pc, NO_PIECE, FL_DOUBLE_PUSH);
                }
            }
        }

        // Captures
        uint64_t caps = g_pawn_att[us][from] & them_occ & target_mask & pin_line;
        while (caps) {
            int to = (int)pop_lsb(&caps);
            if (r == promo_rank) emit_pawn_promotions(list, from, to, pawn_pc, FL_CAPTURE);
            else list->moves[list->count++] = MK_MOVE(from, to, pawn_pc, NO_PIECE, FL_CAPTURE);
        }

        // En-passant (explicit horizontal-pin legality check on king rank)
        if (b->ep_sq >= 0 && (g_pawn_att[us][from] & (1ULL << b->ep_sq))) {
            int cap_sq = b->ep_sq - push_dir;
            uint64_t ep_mask = (1ULL << b->ep_sq);
            if ((ep_mask & pin_line) &&
                (num_checkers == 0 || (checkers & (1ULL << cap_sq)) || (ep_mask & target_mask))) {
                uint64_t occ_ep = (occ ^ (1ULL << from) ^ (1ULL << cap_sq)) | ep_mask;
                uint64_t ortho = b->bb[them_base + 3] | b->bb[them_base + 4];
                uint64_t diag  = b->bb[them_base + 2] | b->bb[them_base + 4];
                if (!(rook_attacks(ksq, occ_ep) & ortho) && !(bishop_attacks(ksq, occ_ep) & diag)) {
                    list->moves[list->count++] = MK_MOVE(from, b->ep_sq, pawn_pc, NO_PIECE, FL_CAPTURE | FL_EP);
                }
            }
        }
    }

    // 3. Knights (pinned knights can never move)
    int knight_pc = us_base + 1;
    uint64_t knights = b->bb[knight_pc] & ~pinned;
    while (knights) {
        int from = (int)pop_lsb(&knights);
        uint64_t m = g_knight_att[from] & target_mask;
        while (m) {
            int to = (int)pop_lsb(&m);
            int fl = (them_occ & (1ULL << to)) ? FL_CAPTURE : 0;
            list->moves[list->count++] = MK_MOVE(from, to, knight_pc, NO_PIECE, fl);
        }
    }

    // 4. Bishops
    int bish_pc = us_base + 2;
    uint64_t bishops = b->bb[bish_pc];
    while (bishops) {
        int from = (int)pop_lsb(&bishops);
        uint64_t pin_line = (pinned & (1ULL << from)) ? g_line_bb[ksq][from] : ~0ULL;
        uint64_t m = bishop_attacks(from, occ) & target_mask & pin_line;
        while (m) {
            int to = (int)pop_lsb(&m);
            int fl = (them_occ & (1ULL << to)) ? FL_CAPTURE : 0;
            list->moves[list->count++] = MK_MOVE(from, to, bish_pc, NO_PIECE, fl);
        }
    }

    // 5. Rooks
    int rook_pc = us_base + 3;
    uint64_t rooks = b->bb[rook_pc];
    while (rooks) {
        int from = (int)pop_lsb(&rooks);
        uint64_t pin_line = (pinned & (1ULL << from)) ? g_line_bb[ksq][from] : ~0ULL;
        uint64_t m = rook_attacks(from, occ) & target_mask & pin_line;
        while (m) {
            int to = (int)pop_lsb(&m);
            int fl = (them_occ & (1ULL << to)) ? FL_CAPTURE : 0;
            list->moves[list->count++] = MK_MOVE(from, to, rook_pc, NO_PIECE, fl);
        }
    }

    // 6. Queens
    int queen_pc = us_base + 4;
    uint64_t queens = b->bb[queen_pc];
    while (queens) {
        int from = (int)pop_lsb(&queens);
        uint64_t pin_line = (pinned & (1ULL << from)) ? g_line_bb[ksq][from] : ~0ULL;
        uint64_t m = (bishop_attacks(from, occ) | rook_attacks(from, occ)) & target_mask & pin_line;
        while (m) {
            int to = (int)pop_lsb(&m);
            int fl = (them_occ & (1ULL << to)) ? FL_CAPTURE : 0;
            list->moves[list->count++] = MK_MOVE(from, to, queen_pc, NO_PIECE, fl);
        }
    }

    return list->count;
}

static const uint8_t CASTLE_MASK[64] = {
    13,15,15,15,12,15,15,14,
    15,15,15,15,15,15,15,15,
    15,15,15,15,15,15,15,15,
    15,15,15,15,15,15,15,15,
    15,15,15,15,15,15,15,15,
    15,15,15,15,15,15,15,15,
    15,15,15,15,15,15,15,15,
     7,15,15,15, 3,15,15,11
};

static inline void toggle_piece(ChessBoard *b, int sq, int pc, int side) {
    uint64_t bit = 1ULL << sq;
    b->bb[pc] ^= bit;
    b->occ[side] ^= bit;
    b->occ[2] ^= bit;
}

void chess_make_move(ChessBoard *b, uint32_t m, UndoInfo *u) {
    int from = MV_FROM(m);
    int to = MV_TO(m);
    int pc = MV_PIECE(m);
    int promo = MV_PROMO(m);
    int flags = MV_FLAGS(m);
    int us = b->side;
    int them = us ^ 1;

    u->move = m;
    u->ep_sq = (int8_t)b->ep_sq;
    u->castle = (uint8_t)b->castle;
    u->captured = NO_PIECE;

    b->ep_sq = -1;
    b->castle &= CASTLE_MASK[from] & CASTLE_MASK[to];

    if (flags & FL_EP) {
        int cap_sq = (us == WHITE) ? (to - 8) : (to + 8);
        int cap_pc = them * 6 + 0;
        u->captured = (uint8_t)cap_pc;
        toggle_piece(b, cap_sq, cap_pc, them);
        b->board[cap_sq] = NO_PIECE;
    } else if (flags & FL_CAPTURE) {
        int cap_pc = b->board[to];
        u->captured = (uint8_t)cap_pc;
        toggle_piece(b, to, cap_pc, them);
    }

    toggle_piece(b, from, pc, us);
    b->board[from] = NO_PIECE;

    int placed = (promo != NO_PIECE) ? promo : pc;
    toggle_piece(b, to, placed, us);
    b->board[to] = (uint8_t)placed;

    if (flags & FL_DOUBLE_PUSH) {
        b->ep_sq = (us == WHITE) ? (from + 8) : (from - 8);
    } else if (flags & FL_CASTLE) {
        int r_from, r_to;
        if (to == 6) { r_from = 7; r_to = 5; }
        else if (to == 2) { r_from = 0; r_to = 3; }
        else if (to == 62) { r_from = 63; r_to = 61; }
        else { r_from = 56; r_to = 59; }
        int rpc = us * 6 + 3;
        toggle_piece(b, r_from, rpc, us);
        toggle_piece(b, r_to, rpc, us);
        b->board[r_from] = NO_PIECE;
        b->board[r_to] = (uint8_t)rpc;
    }

    b->side = them;
}

void chess_unmake_move(ChessBoard *b, const UndoInfo *u) {
    uint32_t m = u->move;
    int from = MV_FROM(m);
    int to = MV_TO(m);
    int pc = MV_PIECE(m);
    int promo = MV_PROMO(m);
    int flags = MV_FLAGS(m);

    b->side ^= 1;
    int us = b->side;
    int them = us ^ 1;
    b->ep_sq = u->ep_sq;
    b->castle = u->castle;

    if (flags & FL_CASTLE) {
        int r_from, r_to;
        if (to == 6) { r_from = 7; r_to = 5; }
        else if (to == 2) { r_from = 0; r_to = 3; }
        else if (to == 62) { r_from = 63; r_to = 61; }
        else { r_from = 56; r_to = 59; }
        int rpc = us * 6 + 3;
        toggle_piece(b, r_to, rpc, us);
        toggle_piece(b, r_from, rpc, us);
        b->board[r_to] = NO_PIECE;
        b->board[r_from] = (uint8_t)rpc;
    }

    int placed = (promo != NO_PIECE) ? promo : pc;
    toggle_piece(b, to, placed, us);
    b->board[to] = NO_PIECE;

    toggle_piece(b, from, pc, us);
    b->board[from] = (uint8_t)pc;

    if (u->captured != NO_PIECE) {
        int cap_sq = (flags & FL_EP) ? ((us == WHITE) ? (to - 8) : (to + 8)) : to;
        toggle_piece(b, cap_sq, u->captured, them);
        b->board[cap_sq] = u->captured;
    }
}

uint64_t chess_simd_board_sig(const ChessBoard *b) {
    v128_t acc = wasm_i64x2_splat(0x9E3779B97F4A7C15ULL);
    const v128_t mul = wasm_i64x2_splat(0xBF58476D1CE4E5B9ULL);
    for (int i = 0; i < 12; i += 2) {
        v128_t v = wasm_v128_load(&b->bb[i]);
        acc = wasm_i64x2_add(wasm_v128_xor(acc, v), mul);
    }
    return (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^ (uint64_t)wasm_i64x2_extract_lane(acc, 1);
}
