module board;
import types;
import attacks;

struct Board {
    ulong[12] pieces;
    ulong[3]  occ;      // 0=WHITE, 1=BLACK, 2=BOTH
    char[64]  mailbox;  // 0..11 or NO_PIECE
    int side;           // WHITE or BLACK
    int castling;       // 4-bit castling rights
    int ep_sq;          // 0..63 or NO_SQ
    int halfmove;
    ulong hash;
}

struct Undo {
    int castling;
    int ep_sq;
    int halfmove;
    ulong hash;
}

// Zobrist hash tables (initialized deterministically via SplitMix64)
ulong[768] g_zobrist_piece;   // indexed by (piece << 6) | sq
ulong[16]  g_zobrist_castle;
ulong[64]  g_zobrist_ep;
ulong      g_zobrist_side;

// Castling rights update mask per square
const int[64] CASTLING_MASK = {
    13, 15, 15, 15, 12, 15, 15, 14, // a1..h1 (a1 clears WQ=2, e1 clears WK|WQ=3, h1 clears WK=1)
    15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15,
     7, 15, 15, 15,  3, 15, 15, 11  // a8..h8 (a8 clears BQ=8, e8 clears BK|BQ=12, h8 clears BK=4)
};

fn void init_zobrist() {
    ulong rng = 0x517CC1B727220A95;
    for (int i = 0; i < 768; i++) {
        g_zobrist_piece[i] = types::splitmix64_next(&rng);
    }
    for (int i = 0; i < 16; i++) {
        g_zobrist_castle[i] = types::splitmix64_next(&rng);
    }
    for (int i = 0; i < 64; i++) {
        g_zobrist_ep[i] = types::splitmix64_next(&rng);
    }
    g_zobrist_side = types::splitmix64_next(&rng);
}

fn ulong compute_hash(Board* b) {
    ulong h = 0;
    for (int pc = 0; pc < 12; pc++) {
        ulong bb = b.pieces[pc];
        while (bb != 0) {
            int sq = types::pop_lsb(&bb);
            h ^= g_zobrist_piece[(pc << 6) | sq];
        }
    }
    h ^= g_zobrist_castle[b.castling & 15];
    if (b.ep_sq != types::NO_SQ) {
        h ^= g_zobrist_ep[b.ep_sq];
    }
    if (b.side == types::BLACK) {
        h ^= g_zobrist_side;
    }
    return h;
}

fn int char_to_piece(char c) {
    switch (c) {
        case 'P': return types::WP;
        case 'N': return types::WN;
        case 'B': return types::WB;
        case 'R': return types::WR;
        case 'Q': return types::WQ;
        case 'K': return types::WK;
        case 'p': return types::BP;
        case 'n': return types::BN;
        case 'b': return types::BB;
        case 'r': return types::BR;
        case 'q': return types::BQ;
        case 'k': return types::BK;
        default:  return types::NO_PIECE;
    }
}

fn bool parse_fen(Board* b, char* fen) {
    for (int i = 0; i < 12; i++) b.pieces[i] = 0;
    b.occ[0] = 0;
    b.occ[1] = 0;
    b.occ[2] = 0;
    for (int sq = 0; sq < 64; sq++) b.mailbox[sq] = (char)types::NO_PIECE;
    b.side = types::WHITE;
    b.castling = 0;
    b.ep_sq = types::NO_SQ;
    b.halfmove = 0;
    b.hash = 0;

    usz idx = 0;
    int rank = 7;
    int file = 0;

    // 1. Piece placement
    while (fen[idx] != 0 && fen[idx] != ' ') {
        char c = fen[idx++];
        if (c == '/') {
            rank--;
            file = 0;
        } else if (c >= '1' && c <= '8') {
            file += (int)(c - '0');
        } else {
            int pc = char_to_piece(c);
            if (pc == types::NO_PIECE || rank < 0 || file > 7) return false;
            int sq = (rank << 3) | file;
            ulong bb = (ulong)1 << (ulong)sq;
            b.pieces[pc] |= bb;
            b.occ[types::piece_color(pc)] |= bb;
            b.mailbox[sq] = (char)pc;
            file++;
        }
    }
    b.occ[types::BOTH] = b.occ[types::WHITE] | b.occ[types::BLACK];

    // 2. Active color
    while (fen[idx] == ' ') idx++;
    if (fen[idx] == 'w') {
        b.side = types::WHITE;
        idx++;
    } else if (fen[idx] == 'b') {
        b.side = types::BLACK;
        idx++;
    } else {
        return false;
    }

    // 3. Castling availability
    while (fen[idx] == ' ') idx++;
    if (fen[idx] == '-') {
        idx++;
    } else {
        while (fen[idx] != 0 && fen[idx] != ' ') {
            char c = fen[idx++];
            if (c == 'K') { b.castling |= types::CASTLE_WK; }
            else if (c == 'Q') { b.castling |= types::CASTLE_WQ; }
            else if (c == 'k') { b.castling |= types::CASTLE_BK; }
            else if (c == 'q') { b.castling |= types::CASTLE_BQ; }
        }
    }

    // 4. En passant target square
    while (fen[idx] == ' ') idx++;
    if (fen[idx] == '-') {
        b.ep_sq = types::NO_SQ;
        idx++;
    } else if (fen[idx] >= 'a' && fen[idx] <= 'h' && fen[idx + 1] >= '1' && fen[idx + 1] <= '8') {
        int ef = (int)(fen[idx] - 'a');
        int er = (int)(fen[idx + 1] - '1');
        b.ep_sq = (er << 3) | ef;
        idx += 2;
    }

    // 5. Optional halfmove clock
    while (fen[idx] == ' ') idx++;
    int hm = 0;
    while (fen[idx] >= '0' && fen[idx] <= '9') {
        hm = hm * 10 + (int)(fen[idx] - '0');
        idx++;
    }
    b.halfmove = hm;

    b.hash = compute_hash(b);
    return true;
}

fn bool is_square_attacked(Board* b, int sq, int by_side) @inline {
    int base = by_side * 6;
    // Pawn attacks: enemy pawns that attack `sq` sit on squares attacked by a pawn of the opposite color at `sq`
    if ((attacks::pawn_attacks(by_side ^ 1, sq) & b.pieces[base + types::PAWN]) != 0) return true;
    if ((attacks::g_knight_attacks[sq] & b.pieces[base + types::KNIGHT]) != 0) return true;
    if ((attacks::g_king_attacks[sq] & b.pieces[base + types::KING]) != 0) return true;

    ulong occ = b.occ[types::BOTH];
    ulong diag_sliders = b.pieces[base + types::BISHOP] | b.pieces[base + types::QUEEN];
    if ((attacks::bishop_attacks(sq, occ) & diag_sliders) != 0) return true;

    ulong orth_sliders = b.pieces[base + types::ROOK] | b.pieces[base + types::QUEEN];
    if ((attacks::rook_attacks(sq, occ) & orth_sliders) != 0) return true;

    return false;
}

fn bool in_check(Board* b, int side) @inline {
    ulong kbb = b.pieces[side * 6 + types::KING];
    if (kbb == 0) return true;
    int ksq = types::lsb_index(kbb);
    return is_square_attacked(b, ksq, side ^ 1);
}

fn bool has_non_pawn_material(Board* b, int side) @inline {
    int base = side * 6;
    return (b.pieces[base + types::KNIGHT]
          | b.pieces[base + types::BISHOP]
          | b.pieces[base + types::ROOK]
          | b.pieces[base + types::QUEEN]) != 0;
}

fn void make_move(Board* b, uint mv, Undo* u) {
    u.castling = b.castling;
    u.ep_sq    = b.ep_sq;
    u.halfmove = b.halfmove;
    u.hash     = b.hash;

    int us    = b.side;
    int them  = us ^ 1;
    int from  = types::move_from(mv);
    int to    = types::move_to(mv);
    int pc    = types::move_piece(mv);
    int cap   = types::move_captured(mv);
    int promo = types::move_promo(mv);
    uint flags = types::move_flags(mv);

    ulong from_bb = (ulong)1 << (ulong)from;
    ulong to_bb   = (ulong)1 << (ulong)to;
    ulong h = b.hash;

    // Remove old castling & ep hash components
    h ^= g_zobrist_castle[b.castling & 15];
    if (b.ep_sq != types::NO_SQ) {
        h ^= g_zobrist_ep[b.ep_sq];
    }

    // Handle capture
    if ((flags & types::FLAG_CAPTURE) != 0) {
        if ((flags & types::FLAG_EP) != 0) {
            int cap_sq = (us == types::WHITE) ? (to - 8) : (to + 8);
            ulong cap_bb = (ulong)1 << (ulong)cap_sq;
            b.pieces[cap] ^= cap_bb;
            b.occ[them]   ^= cap_bb;
            b.mailbox[cap_sq] = (char)types::NO_PIECE;
            h ^= g_zobrist_piece[(cap << 6) | cap_sq];
        } else {
            b.pieces[cap] ^= to_bb;
            b.occ[them]   ^= to_bb;
            h ^= g_zobrist_piece[(cap << 6) | to];
        }
    }

    // Remove moving piece from origin
    b.pieces[pc] ^= from_bb;
    b.occ[us]    ^= from_bb;
    b.mailbox[from] = (char)types::NO_PIECE;
    h ^= g_zobrist_piece[(pc << 6) | from];

    // Place moving (or promoted) piece on destination
    int placed = (promo != types::NO_PIECE) ? promo : pc;
    b.pieces[placed] |= to_bb;
    b.occ[us]        |= to_bb;
    b.mailbox[to] = (char)placed;
    h ^= g_zobrist_piece[(placed << 6) | to];

    // Handle castling rook movement
    if ((flags & types::FLAG_CASTLE) != 0) {
        int r_from = 0;
        int r_to = 0;
        int rook_pc = (us == types::WHITE) ? types::WR : types::BR;
        if (to == types::SQ_G1) { r_from = types::SQ_H1; r_to = types::SQ_F1; }
        else if (to == types::SQ_C1) { r_from = types::SQ_A1; r_to = types::SQ_D1; }
        else if (to == types::SQ_G8) { r_from = types::SQ_H8; r_to = types::SQ_F8; }
        else { r_from = types::SQ_A8; r_to = types::SQ_D8; }

        ulong r_mask = ((ulong)1 << (ulong)r_from) | ((ulong)1 << (ulong)r_to);
        b.pieces[rook_pc] ^= r_mask;
        b.occ[us]         ^= r_mask;
        b.mailbox[r_from] = (char)types::NO_PIECE;
        b.mailbox[r_to]   = (char)rook_pc;
        h ^= g_zobrist_piece[(rook_pc << 6) | r_from];
        h ^= g_zobrist_piece[(rook_pc << 6) | r_to];
    }

    b.occ[types::BOTH] = b.occ[types::WHITE] | b.occ[types::BLACK];

    // Update castling rights
    b.castling &= CASTLING_MASK[from] & CASTLING_MASK[to];
    h ^= g_zobrist_castle[b.castling & 15];

    // Update en passant square
    if ((flags & types::FLAG_DOUBLE_PUSH) != 0) {
        b.ep_sq = (us == types::WHITE) ? (from + 8) : (from - 8);
        h ^= g_zobrist_ep[b.ep_sq];
    } else {
        b.ep_sq = types::NO_SQ;
    }

    // Update halfmove clock
    if (types::piece_type(pc) == types::PAWN || (flags & types::FLAG_CAPTURE) != 0) {
        b.halfmove = 0;
    } else {
        b.halfmove++;
    }

    // Toggle side to move
    b.side = them;
    h ^= g_zobrist_side;
    b.hash = h;
}

fn void unmake_move(Board* b, uint mv, Undo* u) {
    b.side ^= 1;
    int us    = b.side;
    int them  = us ^ 1;
    int from  = types::move_from(mv);
    int to    = types::move_to(mv);
    int pc    = types::move_piece(mv);
    int cap   = types::move_captured(mv);
    int promo = types::move_promo(mv);
    uint flags = types::move_flags(mv);

    b.castling = u.castling;
    b.ep_sq    = u.ep_sq;
    b.halfmove = u.halfmove;
    b.hash     = u.hash;

    ulong from_bb = (ulong)1 << (ulong)from;
    ulong to_bb   = (ulong)1 << (ulong)to;

    // Reverse castling rook movement
    if ((flags & types::FLAG_CASTLE) != 0) {
        int r_from = 0;
        int r_to = 0;
        int rook_pc = (us == types::WHITE) ? types::WR : types::BR;
        if (to == types::SQ_G1) { r_from = types::SQ_H1; r_to = types::SQ_F1; }
        else if (to == types::SQ_C1) { r_from = types::SQ_A1; r_to = types::SQ_D1; }
        else if (to == types::SQ_G8) { r_from = types::SQ_H8; r_to = types::SQ_F8; }
        else { r_from = types::SQ_A8; r_to = types::SQ_D8; }

        ulong r_mask = ((ulong)1 << (ulong)r_from) | ((ulong)1 << (ulong)r_to);
        b.pieces[rook_pc] ^= r_mask;
        b.occ[us]         ^= r_mask;
        b.mailbox[r_to]   = (char)types::NO_PIECE;
        b.mailbox[r_from] = (char)rook_pc;
    }

    // Remove placed piece from destination and restore original piece on origin
    int placed = (promo != types::NO_PIECE) ? promo : pc;
    b.pieces[placed] ^= to_bb;
    b.occ[us]        ^= to_bb;
    b.pieces[pc]     |= from_bb;
    b.occ[us]        |= from_bb;
    b.mailbox[from]   = (char)pc;
    b.mailbox[to]     = (char)types::NO_PIECE;

    // Restore captured piece
    if ((flags & types::FLAG_CAPTURE) != 0) {
        if ((flags & types::FLAG_EP) != 0) {
            int cap_sq = (us == types::WHITE) ? (to - 8) : (to + 8);
            ulong cap_bb = (ulong)1 << (ulong)cap_sq;
            b.pieces[cap] |= cap_bb;
            b.occ[them]   |= cap_bb;
            b.mailbox[cap_sq] = (char)cap;
        } else {
            b.pieces[cap] |= to_bb;
            b.occ[them]   |= to_bb;
            b.mailbox[to]  = (char)cap;
        }
    }

    b.occ[types::BOTH] = b.occ[types::WHITE] | b.occ[types::BLACK];
}

fn void make_null_move(Board* b, Undo* u) {
    u.castling = b.castling;
    u.ep_sq    = b.ep_sq;
    u.halfmove = b.halfmove;
    u.hash     = b.hash;

    if (b.ep_sq != types::NO_SQ) {
        b.hash ^= g_zobrist_ep[b.ep_sq];
        b.ep_sq = types::NO_SQ;
    }
    b.side ^= 1;
    b.hash ^= g_zobrist_side;
    b.halfmove++;
}

fn void unmake_null_move(Board* b, Undo* u) {
    b.side     ^= 1;
    b.castling  = u.castling;
    b.ep_sq     = u.ep_sq;
    b.halfmove  = u.halfmove;
    b.hash      = u.hash;
}
