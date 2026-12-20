module eval;
import types;
import attacks;
import board;

// PeSTO-inspired middlegame and endgame material values (centipawns)
const int[6] MG_VALUE = { 82, 337, 365, 477, 1025, 0 };
const int[6] EG_VALUE = { 94, 281, 297, 512,  936, 0 };

// Game phase weights per piece type (total initial phase = 4*1 + 4*1 + 4*2 + 2*4 = 24)
const int[6] PHASE_WEIGHT = { 0, 1, 1, 2, 4, 0 };

// Piece-square tables written visually from rank 8 (index 0..7) down to rank 1 (index 56..63).
// White uses index (sq ^ 56); Black uses index (sq).

const int[64] MG_PAWN_PST = {
      0,   0,   0,   0,   0,   0,   0,   0,
     98, 134,  61,  95,  68, 126,  34, -11,
     -6,   7,  26,  31,  65,  56,  25, -20,
    -14,  13,   6,  21,  23,  12,  17, -23,
    -27,  -2,  -5,  12,  17,   6,  10, -25,
    -26,  -4,  -4, -10,   3,   3,  33, -12,
    -35,  -1, -20, -23, -15,  24,  38, -22,
      0,   0,   0,   0,   0,   0,   0,   0
};

const int[64] EG_PAWN_PST = {
      0,   0,   0,   0,   0,   0,   0,   0,
    178, 173, 158, 134, 147, 132, 165, 187,
     94, 100,  85,  67,  56,  53,  82,  84,
     32,  24,  13,   5,  -2,   4,  17,  17,
     13,   9,  -3,  -7,  -7,  -8,   3,  -1,
      4,   7,  -6,   1,   0,  -5,  -1,  -8,
     13,   8,   8,  10,  13,   0,   2,  -7,
      0,   0,   0,   0,   0,   0,   0,   0
};

const int[64] MG_KNIGHT_PST = {
   -167, -89, -34, -49,  61, -97, -15,-107,
    -73, -41,  72,  36,  23,  62,   7, -17,
    -47,  60,  37,  65,  84, 129,  73,  44,
     -9,  17,  19,  53,  37,  69,  18,  22,
    -13,   4,  16,  13,  28,  19,  21,  -8,
    -23,  -9,  12,  10,  19,  17,  25, -16,
    -29, -53, -12,  -3,  -1,  18, -14, -19,
   -105, -21, -58, -33, -17, -28, -19, -23
};

const int[64] EG_KNIGHT_PST = {
    -58, -38, -13, -28, -31, -27, -63, -99,
    -25,  -8, -25,  -2,  -9, -25, -24, -52,
    -24, -20,  10,   9,  -1,  -9, -19, -41,
    -17,   3,  22,  22,  22,  11,   8, -18,
    -18,  -6,  16,  25,  16,  17,   4, -18,
    -23,  -3,  -1,  15,  10,  -3, -20, -22,
    -42, -20, -10,  -5,  -2, -20, -23, -44,
    -29, -51, -23, -15, -22, -18, -50, -64
};

const int[64] MG_BISHOP_PST = {
    -29,   4, -82, -37, -25, -42,   7,  -8,
    -26,  16, -18, -13,  30,  59,  18, -47,
    -16,  37,  43,  40,  35,  50,  37,  -2,
     -4,   5,  19,  50,  37,  37,   7,  -2,
     -6,  13,  13,  26,  34,  12,  10,   4,
      0,  15,  15,  15,  14,  27,  18,  10,
      4,  15,  16,   0,   7,  21,  33,   1,
    -33,  -3, -14, -21, -13, -12, -39, -21
};

const int[64] EG_BISHOP_PST = {
    -14, -21, -11,  -8,  -7,  -9, -17, -24,
     -8,  -4,   7, -12,  -3, -13,  -4, -14,
      2,  -8,   0,  -1,  -2,   6,   0,   4,
     -3,   9,  12,   9,  14,  10,   3,   2,
     -6,   3,  13,  19,   7,  10,  -3,  -9,
    -12,  -3,   8,  10,  13,   3,  -7, -15,
    -14, -18,  -7,  -1,   4,  -9, -15, -27,
    -23,  -9, -23,  -5,  -9, -16,  -5, -17
};

const int[64] MG_ROOK_PST = {
     32,  42,  32,  51,  63,   9,  31,  43,
     27,  32,  58,  62,  80,  67,  26,  44,
     -5,  19,  26,  36,  17,  45,  61,  16,
    -24, -11,   7,  26,  24,  35,  -8, -20,
    -36, -26, -12,  -1,   9,  -7,   6, -23,
    -45, -25, -16, -17,   3,   0,  -5, -33,
    -44, -16, -20,  -9,  -1,  11,  -6, -71,
    -19, -13,   1,  17,  16,   7, -37, -26
};

const int[64] EG_ROOK_PST = {
     13,  10,  18,  15,  12,  12,   8,   5,
     11,  13,  13,  11,  -3,   3,   8,   3,
      7,   7,   7,   5,   4,  -3,  -5,  -3,
      4,   3,  13,   1,   2,   1,  -1,   2,
      3,   5,   8,   4,  -5,  -6,  -8, -11,
     -4,   0,  -5,  -1,  -7, -12,  -8, -16,
     -6,  -6,   0,   2,  -9,  -9, -11,  -3,
     -9,   2,   3,  -1,  -5, -13,   4, -20
};

const int[64] MG_QUEEN_PST = {
    -28,   0,  29,  12,  59,  44,  43,  45,
    -24, -39,  -5,   1, -16,  57,  28,  54,
    -13, -17,   7,   8,  29,  56,  47,  57,
    -27, -27, -16, -16,  -1,  17,  -2,   1,
     -9, -26,  -9, -10,  -2,  -4,   3,  -3,
    -14,   2, -11,  -2,  -5,   2,  14,   5,
    -35,  -8,  11,   2,   8,  15,  -3,   1,
     -1, -18,  -9,  10, -15, -25, -31, -50
};

const int[64] EG_QUEEN_PST = {
     -9,  22,  22,  27,  27,  19,  10,  20,
    -17,  20,  32,  41,  58,  25,  30,   0,
    -20,   6,   9,  49,  47,  35,  19,   9,
      3,  22,  24,  45,  57,  40,  57,  36,
    -18,  28,  19,  47,  31,  34,  39,  23,
    -16, -27,  15,   6,   9,  17,  10,   5,
    -22, -23, -30, -16, -16, -23, -36, -32,
    -33, -28, -22, -43,  -5, -32, -20, -41
};

const int[64] MG_KING_PST = {
    -65,  23,  16, -15, -56, -34,   2,  13,
     29,  -1, -20,  -7,  -8,  -4, -38, -29,
     -9,  24,   2, -16, -20,   6,  22, -22,
    -17, -20, -12, -27, -30, -25, -14, -36,
    -49,  -1, -27, -39, -46, -44, -33, -51,
    -14, -14, -22, -46, -44, -30, -15, -27,
      1,   7,  -8, -64, -43, -16,   9,   8,
    -15,  36,  12, -54,   8, -28,  24,  14
};

const int[64] EG_KING_PST = {
    -74, -35, -18, -18, -11,  15,   4, -17,
    -12,  17,  14,  17,  17,  38,  23,  11,
     10,  17,  23,  15,  20,  45,  44,  13,
     -8,  22,  24,  27,  26,  33,  26,   3,
    -18,  -4,  21,  24,  27,  23,   9, -11,
    -19,  -3,  11,  21,  23,  16,   7,  -9,
    -27, -11,   4,  13,  14,   4,  -5, -17,
    -53, -34, -21, -11, -28, -14, -24, -43
};

const ulong[8] FILE_MASKS = {
    types::FILE_A, types::FILE_B, types::FILE_C, types::FILE_D,
    types::FILE_E, types::FILE_F, types::FILE_G, types::FILE_H
};

const int[8] PASSED_MG = { 0,  5, 10, 20, 35, 60, 100, 0 };
const int[8] PASSED_EG = { 0, 10, 18, 32, 55, 90, 145, 0 };

// Precomputed pawn-structure masks
ulong[8]   g_adj_file_masks;
ulong[128] g_passed_pawn_masks; // indexed by (color << 6) | sq

fn void init_eval() {
    for (int f = 0; f < 8; f++) {
        ulong adj = 0;
        if (f > 0) adj |= FILE_MASKS[f - 1];
        if (f < 7) adj |= FILE_MASKS[f + 1];
        g_adj_file_masks[f] = adj;
    }

    for (int sq = 0; sq < 64; sq++) {
        int r = sq >> 3;
        int f = sq & 7;
        ulong span = FILE_MASKS[f] | g_adj_file_masks[f];

        ulong w_ahead = 0;
        for (int r2 = r + 1; r2 <= 7; r2++) {
            w_ahead |= (ulong)0xFF << (ulong)(r2 << 3);
        }
        g_passed_pawn_masks[sq] = span & w_ahead;

        ulong b_ahead = 0;
        for (int r2 = r - 1; r2 >= 0; r2--) {
            b_ahead |= (ulong)0xFF << (ulong)(r2 << 3);
        }
        g_passed_pawn_masks[64 + sq] = span & b_ahead;
    }
}

fn int evaluate(Board* b) {
    int mg = 0;
    int eg = 0;
    int phase = 0;

    ulong occ      = b.occ[types::BOTH];
    ulong w_occ    = b.occ[types::WHITE];
    ulong b_occ    = b.occ[types::BLACK];
    ulong w_pawns  = b.pieces[types::WP];
    ulong b_pawns  = b.pieces[types::BP];
    ulong all_pawns = w_pawns | b_pawns;

    // White pieces
    {
        // White Pawns
        ulong bb = w_pawns;
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int idx = sq ^ 56;
            int f = sq & 7;
            int r = sq >> 3;
            mg += MG_VALUE[types::PAWN] + MG_PAWN_PST[idx];
            eg += EG_VALUE[types::PAWN] + EG_PAWN_PST[idx];

            // Doubled pawn penalty
            if ((w_pawns & FILE_MASKS[f] & ~((ulong)1 << (ulong)sq)) != 0) {
                mg -= 10;
                eg -= 18;
            }
            // Isolated pawn penalty
            if ((w_pawns & g_adj_file_masks[f]) == 0) {
                mg -= 14;
                eg -= 16;
            }
            // Passed pawn bonus
            if ((b_pawns & g_passed_pawn_masks[sq]) == 0) {
                mg += PASSED_MG[r];
                eg += PASSED_EG[r];
            }
        }

        // White Knights
        bb = b.pieces[types::WN];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int idx = sq ^ 56;
            mg += MG_VALUE[types::KNIGHT] + MG_KNIGHT_PST[idx];
            eg += EG_VALUE[types::KNIGHT] + EG_KNIGHT_PST[idx];
            phase += PHASE_WEIGHT[types::KNIGHT];

            int mob = types::popcnt64(attacks::g_knight_attacks[sq] & ~w_occ);
            mg += (mob - 4) * 4;
            eg += (mob - 4) * 3;
        }

        // White Bishops
        bb = b.pieces[types::WB];
        int wb_count = 0;
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int idx = sq ^ 56;
            wb_count++;
            mg += MG_VALUE[types::BISHOP] + MG_BISHOP_PST[idx];
            eg += EG_VALUE[types::BISHOP] + EG_BISHOP_PST[idx];
            phase += PHASE_WEIGHT[types::BISHOP];

            int mob = types::popcnt64(attacks::bishop_attacks(sq, occ) & ~w_occ);
            mg += (mob - 6) * 4;
            eg += (mob - 6) * 4;
        }
        if (wb_count >= 2) {
            mg += 30;
            eg += 45;
        }

        // White Rooks
        bb = b.pieces[types::WR];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int idx = sq ^ 56;
            int f = sq & 7;
            mg += MG_VALUE[types::ROOK] + MG_ROOK_PST[idx];
            eg += EG_VALUE[types::ROOK] + EG_ROOK_PST[idx];
            phase += PHASE_WEIGHT[types::ROOK];

            if ((all_pawns & FILE_MASKS[f]) == 0) {
                mg += 20;
                eg += 10;
            } else if ((w_pawns & FILE_MASKS[f]) == 0) {
                mg += 10;
                eg += 5;
            }

            int mob = types::popcnt64(attacks::rook_attacks(sq, occ) & ~w_occ);
            mg += (mob - 7) * 2;
            eg += (mob - 7) * 3;
        }

        // White Queens
        bb = b.pieces[types::WQ];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int idx = sq ^ 56;
            mg += MG_VALUE[types::QUEEN] + MG_QUEEN_PST[idx];
            eg += EG_VALUE[types::QUEEN] + EG_QUEEN_PST[idx];
            phase += PHASE_WEIGHT[types::QUEEN];

            int mob = types::popcnt64(attacks::queen_attacks(sq, occ) & ~w_occ);
            mg += (mob - 14) * 1;
            eg += (mob - 14) * 2;
        }

        // White King + pawn shield
        bb = b.pieces[types::WK];
        if (bb != 0) {
            int sq = types::lsb_index(bb);
            int idx = sq ^ 56;
            mg += MG_KING_PST[idx];
            eg += EG_KING_PST[idx];

            int kr = sq >> 3;
            int kf = sq & 7;
            if (kr <= 1) {
                ulong shield = (FILE_MASKS[kf] | g_adj_file_masks[kf]) & (types::RANK_2 | types::RANK_3);
                mg += types::popcnt64(w_pawns & shield) * 10;
            }
        }
    }

    // Black pieces
    {
        // Black Pawns
        ulong bb = b_pawns;
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int f = sq & 7;
            int r = 7 - (sq >> 3);
            mg -= MG_VALUE[types::PAWN] + MG_PAWN_PST[sq];
            eg -= EG_VALUE[types::PAWN] + EG_PAWN_PST[sq];

            if ((b_pawns & FILE_MASKS[f] & ~((ulong)1 << (ulong)sq)) != 0) {
                mg += 10;
                eg += 18;
            }
            if ((b_pawns & g_adj_file_masks[f]) == 0) {
                mg += 14;
                eg += 16;
            }
            if ((w_pawns & g_passed_pawn_masks[64 + sq]) == 0) {
                mg -= PASSED_MG[r];
                eg -= PASSED_EG[r];
            }
        }

        // Black Knights
        bb = b.pieces[types::BN];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            mg -= MG_VALUE[types::KNIGHT] + MG_KNIGHT_PST[sq];
            eg -= EG_VALUE[types::KNIGHT] + EG_KNIGHT_PST[sq];
            phase += PHASE_WEIGHT[types::KNIGHT];

            int mob = types::popcnt64(attacks::g_knight_attacks[sq] & ~b_occ);
            mg -= (mob - 4) * 4;
            eg -= (mob - 4) * 3;
        }

        // Black Bishops
        bb = b.pieces[types::BB];
        int bb_count = 0;
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            bb_count++;
            mg -= MG_VALUE[types::BISHOP] + MG_BISHOP_PST[sq];
            eg -= EG_VALUE[types::BISHOP] + EG_BISHOP_PST[sq];
            phase += PHASE_WEIGHT[types::BISHOP];

            int mob = types::popcnt64(attacks::bishop_attacks(sq, occ) & ~b_occ);
            mg -= (mob - 6) * 4;
            eg -= (mob - 6) * 4;
        }
        if (bb_count >= 2) {
            mg -= 30;
            eg -= 45;
        }

        // Black Rooks
        bb = b.pieces[types::BR];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            int f = sq & 7;
            mg -= MG_VALUE[types::ROOK] + MG_ROOK_PST[sq];
            eg -= EG_VALUE[types::ROOK] + EG_ROOK_PST[sq];
            phase += PHASE_WEIGHT[types::ROOK];

            if ((all_pawns & FILE_MASKS[f]) == 0) {
                mg -= 20;
                eg -= 10;
            } else if ((b_pawns & FILE_MASKS[f]) == 0) {
                mg -= 10;
                eg -= 5;
            }

            int mob = types::popcnt64(attacks::rook_attacks(sq, occ) & ~b_occ);
            mg -= (mob - 7) * 2;
            eg -= (mob - 7) * 3;
        }

        // Black Queens
        bb = b.pieces[types::BQ];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            mg -= MG_VALUE[types::QUEEN] + MG_QUEEN_PST[sq];
            eg -= EG_VALUE[types::QUEEN] + EG_QUEEN_PST[sq];
            phase += PHASE_WEIGHT[types::QUEEN];

            int mob = types::popcnt64(attacks::queen_attacks(sq, occ) & ~b_occ);
            mg -= (mob - 14) * 1;
            eg -= (mob - 14) * 2;
        }

        // Black King + pawn shield
        bb = b.pieces[types::BK];
        if (bb != 0) {
            int sq = types::lsb_index(bb);
            mg -= MG_KING_PST[sq];
            eg -= EG_KING_PST[sq];

            int kr = sq >> 3;
            int kf = sq & 7;
            if (kr >= 6) {
                ulong shield = (FILE_MASKS[kf] | g_adj_file_masks[kf]) & (types::RANK_7 | types::RANK_6);
                mg -= types::popcnt64(b_pawns & shield) * 10;
            }
        }
    }

    // Tapered middlegame/endgame interpolation
    if (phase > 24) phase = 24;
    int score = (mg * phase + eg * (24 - phase)) / 24;

    // Small tempo bonus for side to move
    return (b.side == types::WHITE) ? (score + 10) : (-score + 10);
}
