#ifndef CHESS_NNUE_HPP
#define CHESS_NNUE_HPP

#include "bitboard.hpp"
#include <stdint.h>

namespace nnue {

// HalfKP architecture:
//   Input features per perspective: 64 king squares * 10 non-king piece types * 64 piece squares = 40,960
//   Feature Transformer:            40,960 -> 128 int16 per perspective (256 total concatenated)
//   FC1 (quantized int8 affine):    256 -> 32 + Clipped ReLU [0, 127]
//   FC2 (quantized int8 affine):    32  -> 32 + Clipped ReLU [0, 127]
//   FC3 (output affine):            32  -> 1  int32 -> centipawns
constexpr int HALFKP_INPUTS = 64 * 10 * 64; // 40,960
constexpr int L1_HALF       = 128;
constexpr int L1_TOTAL      = L1_HALF * 2;  // 256
constexpr int L2_SIZE       = 32;
constexpr int L3_SIZE       = 32;
constexpr int MAX_PLY       = 64;

struct alignas(16) Accumulator {
    int16_t v[2][L1_HALF]; // [WHITE=0, BLACK=1]
    bool    computed[2];
    int8_t  king_sq[2];
    chess::DirtyPiece dirty;
};

struct HalfKPNetwork {
    // Allocated in glorp_malloc heap (reset per benchmark call):
    // ft_weights[HALFKP_INPUTS * L1_HALF] = 40960 * 128 * 2 = 10,485,760 bytes
    int16_t *ft_weights;
    alignas(16) int16_t ft_bias[L1_HALF];

    alignas(16) int8_t  fc1_weights[L2_SIZE][L1_TOTAL];
    alignas(16) int32_t fc1_bias[L2_SIZE];

    alignas(16) int8_t  fc2_weights[L3_SIZE][L2_SIZE];
    alignas(16) int32_t fc2_bias[L3_SIZE];

    alignas(16) int8_t  fc3_weights[L3_SIZE];
    int32_t             fc3_bias;
};

struct EvalStats {
    uint64_t eval_calls;
    uint64_t incremental_updates;
    uint64_t full_refreshes;
    uint64_t exact_checks_passed;
    uint64_t exact_checks_failed;
};

class Evaluator {
public:
    HalfKPNetwork net;
    Accumulator   stack[MAX_PLY];
    EvalStats     stats;

    void init_network();
    void reset_for_position(const chess::Position &pos);

    // Push a lazy delta frame onto stack[ply] after Position::do_move()
    inline void push_delta(int ply, const chess::Position &pos, const chess::DirtyPiece &dp) {
        Accumulator &a = stack[ply];
        a.computed[0] = false;
        a.computed[1] = false;
        a.king_sq[0] = static_cast<int8_t>(pos.king_sq[chess::WHITE]);
        a.king_sq[1] = static_cast<int8_t>(pos.king_sq[chess::BLACK]);
        a.dirty = dp;
    }

    // Copy accumulator frame on null move (no board change)
    inline void push_null(int ply) {
        stack[ply] = stack[ply - 1];
    }

    // Evaluate position at `ply` (lazily resolves sparse feature delta stack first!)
    int32_t evaluate(const chess::Position &pos, int ply);

    // Verify incremental accumulator at `ply` matches a full fresh HalfKP refresh bit-for-bit
    bool verify_incremental_exact(const chess::Position &pos, int ply);

private:
    void refresh_perspective(const chess::Position &pos, chess::Color persp, int16_t *dst);
    void update_perspective(const chess::Position &pos, int ply, chess::Color persp);
    int32_t forward_affine(const Accumulator &acc, chess::Color stm) const;
};

// Maps (perspective, king_sq, piece, piece_sq) -> HalfKP feature index [0..40959]
inline int halfkp_index(chess::Color persp, int ksq, chess::Piece p, int sq) {
    // Orient board so perspective's side is always on bottom (ranks 0..7)
    int orient_ksq = (persp == chess::WHITE) ? ksq : chess::flip_sq(ksq);
    int orient_sq  = (persp == chess::WHITE) ? sq  : chess::flip_sq(sq);
    chess::PieceType pt = chess::type_of(p); // 1..5 (P..Q, never KING)
    bool same_color = (chess::color_of(p) == persp);
    int p_idx = (static_cast<int>(pt) - 1) + (same_color ? 0 : 5); // 0..9
    return (orient_ksq * 640) + (p_idx * 64) + orient_sq;
}

} // namespace nnue

#endif // CHESS_NNUE_HPP
