#ifndef CHESS_BITBOARD_HPP
#define CHESS_BITBOARD_HPP

#include <stdint.h>
#include <stddef.h>

namespace chess {

using Bitboard = uint64_t;

enum Color : uint8_t { WHITE = 0, BLACK = 1, COLOR_NB = 2 };

enum PieceType : uint8_t {
    PT_NONE = 0,
    PAWN = 1,
    KNIGHT = 2,
    BISHOP = 3,
    ROOK = 4,
    QUEEN = 5,
    KING = 6,
    PT_NB = 7
};

// Piece encoding: 0 = EMPTY, 1..6 = White P..K, 9..14 = Black P..K (bit 3 = color)
enum Piece : uint8_t {
    NO_PIECE = 0,
    W_PAWN = 1, W_KNIGHT = 2, W_BISHOP = 3, W_ROOK = 4, W_QUEEN = 5, W_KING = 6,
    B_PAWN = 9, B_KNIGHT = 10, B_BISHOP = 11, B_ROOK = 12, B_QUEEN = 13, B_KING = 14
};

constexpr inline Color operator~(Color c) { return static_cast<Color>(c ^ 1); }
constexpr inline Piece make_piece(Color c, PieceType pt) { return static_cast<Piece>((c << 3) | pt); }
constexpr inline Color color_of(Piece p) { return static_cast<Color>((p >> 3) & 1); }
constexpr inline PieceType type_of(Piece p) { return static_cast<PieceType>(p & 7); }

constexpr inline int file_of(int sq) { return sq & 7; }
constexpr inline int rank_of(int sq) { return sq >> 3; }
constexpr inline int make_sq(int f, int r) { return (r << 3) | f; }
constexpr inline int flip_sq(int sq) { return sq ^ 56; }

constexpr inline int popcount(Bitboard b) { return __builtin_popcountll(b); }
constexpr inline int lsb(Bitboard b) { return __builtin_ctzll(b); }
constexpr inline int pop_lsb(Bitboard &b) {
    int s = __builtin_ctzll(b);
    b &= b - 1;
    return s;
}

// Move encoding (16-bit):
// bits 0..5:   from square (0..63)
// bits 6..11:  to square (0..63)
// bits 12..13: promotion piece type - KNIGHT (0=N, 1=B, 2=R, 3=Q)
// bits 14..15: special flags (0=normal, 1=promotion, 2=en passant, 3=castling)
using Move = uint16_t;
constexpr Move MOVE_NONE = 0;

enum MoveFlag : uint16_t {
    FLAG_NORMAL = 0 << 14,
    FLAG_PROMO  = 1 << 14,
    FLAG_EP     = 2 << 14,
    FLAG_CASTLE = 3 << 14
};

constexpr inline Move make_move(int from, int to, MoveFlag flag = FLAG_NORMAL, PieceType promo = KNIGHT) {
    return static_cast<Move>((from & 63) | ((to & 63) << 6) | (((promo - KNIGHT) & 3) << 12) | flag);
}
constexpr inline int move_from(Move m) { return m & 63; }
constexpr inline int move_to(Move m) { return (m >> 6) & 63; }
constexpr inline MoveFlag move_flag(Move m) { return static_cast<MoveFlag>(m & (3u << 14)); }
constexpr inline PieceType move_promo(Move m) { return static_cast<PieceType>(((m >> 12) & 3) + KNIGHT); }

// Castling rights bitmask
constexpr uint8_t CASTLE_WK = 1;
constexpr uint8_t CASTLE_WQ = 2;
constexpr uint8_t CASTLE_BK = 4;
constexpr uint8_t CASTLE_BQ = 8;

// Sparse feature delta record for incremental HalfKP NNUE accumulator updates
struct DirtyPiece {
    int8_t dirty_num;    // 1..3 piece transitions (e.g., move, capture, castling)
    Piece  piece[3];
    int8_t from[3];      // -1 if newly added (e.g., promoted piece)
    int8_t to[3];        // -1 if removed (e.g., captured piece)
};

struct UndoState {
    uint64_t hash;
    Piece    captured;
    uint8_t  castling;
    int8_t   ep_sq;
    uint8_t  halfmove;
    DirtyPiece dirty;
};

struct MoveList {
    Move moves[256];
    int  count = 0;
    inline void push(Move m) { moves[count++] = m; }
};

void init_tables();

Bitboard knight_attacks(int sq);
Bitboard king_attacks(int sq);
Bitboard pawn_attacks(Color c, int sq);
Bitboard bishop_attacks(int sq, Bitboard occ);
Bitboard rook_attacks(int sq, Bitboard occ);
inline Bitboard queen_attacks(int sq, Bitboard occ) {
    return bishop_attacks(sq, occ) | rook_attacks(sq, occ);
}

struct Position {
    Bitboard by_type[PT_NB];
    Bitboard by_color[COLOR_NB];
    Piece    board[64];
    Color    side_to_move;
    uint8_t  castling;
    int8_t   ep_sq;
    uint8_t  halfmove;
    uint64_t hash;
    int      king_sq[COLOR_NB];

    void clear();
    bool set_fen(const char *fen);
    void put_piece(Piece p, int sq);
    void remove_piece(int sq);

    inline Bitboard occ() const { return by_color[WHITE] | by_color[BLACK]; }
    inline Bitboard pieces(Color c, PieceType pt) const { return by_color[c] & by_type[pt]; }
    bool is_square_attacked(int sq, Color by) const;
    inline bool in_check() const { return is_square_attacked(king_sq[side_to_move], ~side_to_move); }

    bool do_move(Move m, UndoState &st);
    void undo_move(Move m, const UndoState &st);
    void do_null_move(UndoState &st);
    void undo_null_move(const UndoState &st);

    void gen_pseudo_legal(MoveList &list, bool captures_only) const;
    int  gen_legal(MoveList &list, bool captures_only);
};

} // namespace chess

#endif // CHESS_BITBOARD_HPP
