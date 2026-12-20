#include "nnue.hpp"
#include "glorp_shim.h"
#include <wasm_simd128.h>

namespace nnue {

// Classical PeSTO-inspired piece values & PSTs used as structured chess priors when
// synthesizing the deterministic factored HalfKP neural weight tensor so the engine
// exhibits strong tactical/positional move ordering and realistic search trees.
static constexpr int16_t PIECE_VAL[5] = { 100, 320, 330, 500, 900 };

static constexpr int8_t PAWN_PST[64] = {
     0,  0,  0,  0,  0,  0,  0,  0,
     5, 10, 10,-20,-20, 10, 10,  5,
     5, -5,-10,  0,  0,-10, -5,  5,
     0,  0,  0, 22, 22,  0,  0,  0,
     5,  5, 10, 27, 27, 10,  5,  5,
    10, 10, 20, 32, 32, 20, 10, 10,
    50, 50, 50, 50, 50, 50, 50, 50,
     0,  0,  0,  0,  0,  0,  0,  0
};

static constexpr int8_t KNIGHT_PST[64] = {
   -50,-40,-30,-30,-30,-30,-40,-50,
   -40,-20,  0,  5,  5,  0,-20,-40,
   -30,  5, 10, 15, 15, 10,  5,-30,
   -30,  0, 15, 20, 20, 15,  0,-30,
   -30,  5, 15, 20, 20, 15,  5,-30,
   -30,  0, 10, 15, 15, 10,  0,-30,
   -40,-20,  0,  0,  0,  0,-20,-40,
   -50,-40,-30,-30,-30,-30,-40,-50
};

static constexpr int8_t BISHOP_PST[64] = {
   -20,-10,-10,-10,-10,-10,-10,-20,
   -10,  5,  0,  0,  0,  0,  5,-10,
   -10, 10, 10, 10, 10, 10, 10,-10,
   -10,  0, 10, 10, 10, 10,  0,-10,
   -10,  5,  5, 10, 10,  5,  5,-10,
   -10,  0,  5, 10, 10,  5,  0,-10,
   -10,  0,  0,  0,  0,  0,  0,-10,
   -20,-10,-10,-10,-10,-10,-10,-20
};

static constexpr int8_t ROOK_PST[64] = {
     0,  0,  5, 10, 10,  5,  0,  0,
    -5,  0,  0,  0,  0,  0,  0, -5,
    -5,  0,  0,  0,  0,  0,  0, -5,
    -5,  0,  0,  0,  0,  0,  0, -5,
    -5,  0,  0,  0,  0,  0,  0, -5,
    -5,  0,  0,  0,  0,  0,  0, -5,
     5, 12, 12, 12, 12, 12, 12,  5,
     0,  0,  0,  5,  5,  0,  0,  0
};

static constexpr int8_t QUEEN_PST[64] = {
   -20,-10,-10, -5, -5,-10,-10,-20,
   -10,  0,  5,  0,  0,  0,  0,-10,
   -10,  5,  5,  5,  5,  5,  0,-10,
     0,  0,  5,  5,  5,  5,  0, -5,
    -5,  0,  5,  5,  5,  5,  0, -5,
   -10,  0,  5,  5,  5,  5,  0,-10,
   -10,  0,  0,  0,  0,  0,  0,-10,
   -20,-10,-10, -5, -5,-10,-10,-20
};

static int16_t pst_score(int pt_idx, int sq) {
    switch (pt_idx) {
        case 0: return PAWN_PST[sq];
        case 1: return KNIGHT_PST[sq];
        case 2: return BISHOP_PST[sq];
        case 3: return ROOK_PST[sq];
        default: return QUEEN_PST[sq];
    }
}

void Evaluator::init_network() {
    stats = EvalStats{0, 0, 0, 0, 0};

    // Allocate 40,960 x 128 int16 HalfKP feature transformer weights (~10 MB) on glorp heap
    const size_t total_ft = static_cast<size_t>(HALFKP_INPUTS) * L1_HALF;
    net.ft_weights = static_cast<int16_t *>(glorp_malloc(total_ft * sizeof(int16_t)));

    uint64_t rng = 0x4E4E55455F484B50ULL; // "NNUE_HKP"
    auto next_i8 = [&](int range) -> int8_t {
        uint64_t z = glorp_splitmix64(&rng);
        int v = static_cast<int>(z % static_cast<uint64_t>(2 * range + 1)) - range;
        return static_cast<int8_t>(v);
    };

    // Build factored basis tables: king_basis[64][128] and piece_basis[640][128]
    // then expand via SIMD128 wasm_i16x8_add into the full 40,960 x 128 HalfKP table!
    int16_t *king_basis  = static_cast<int16_t *>(glorp_malloc(64 * L1_HALF * sizeof(int16_t)));
    int16_t *piece_basis = static_cast<int16_t *>(glorp_malloc(640 * L1_HALF * sizeof(int16_t)));

    for (int h = 0; h < L1_HALF; h++) {
        net.ft_bias[h] = static_cast<int16_t>(32 + next_i8(12));
    }

    for (int ksq = 0; ksq < 64; ksq++) {
        int kf = chess::file_of(ksq), kr = chess::rank_of(ksq);
        // King safety / castled shelter feature bias
        int16_t k_safe = static_cast<int16_t>((kr == 0 && (kf <= 2 || kf >= 6)) ? 4 : -2);
        for (int h = 0; h < L1_HALF; h++) {
            int16_t base = static_cast<int16_t>(next_i8(6));
            if (h < 16) base = static_cast<int16_t>(base + k_safe);
            king_basis[ksq * L1_HALF + h] = base;
        }
    }

    for (int p_idx = 0; p_idx < 10; p_idx++) {
        bool friendly = (p_idx < 5);
        int pt = friendly ? p_idx : (p_idx - 5);
        int16_t mat_sign = friendly ? 1 : -1;
        for (int sq = 0; sq < 64; sq++) {
            int eval_sq = friendly ? sq : chess::flip_sq(sq);
            int16_t prior = static_cast<int16_t>((PIECE_VAL[pt] + pst_score(pt, eval_sq)) / 12);
            int row = (p_idx * 64 + sq) * L1_HALF;
            for (int h = 0; h < L1_HALF; h++) {
                int16_t w = static_cast<int16_t>(next_i8(14));
                // Dedicated structured channels carry strong material & positional signal
                if (h < 8) {
                    w = static_cast<int16_t>(w / 2 + mat_sign * (prior / 2));
                } else if (h < 16) {
                    w = static_cast<int16_t>(w / 2 - mat_sign * (prior / 3));
                }
                piece_basis[row + h] = w;
            }
        }
    }

    // SIMD128 expansion: ft_weights[(ksq*640 + ps)*128 + h] = king_basis[ksq] + piece_basis[ps]
    for (int ksq = 0; ksq < 64; ksq++) {
        const int16_t *kb = &king_basis[ksq * L1_HALF];
        int kf = chess::file_of(ksq), kr = chess::rank_of(ksq);
        for (int ps = 0; ps < 640; ps++) {
            const int16_t *pb = &piece_basis[ps * L1_HALF];
            int16_t *dst = &net.ft_weights[(ksq * 640 + ps) * L1_HALF];
            int sq = ps & 63;
            int df = chess::file_of(sq) - kf;
            int dr = chess::rank_of(sq) - kr;
            if (df < 0) df = -df;
            if (dr < 0) dr = -dr;
            // King-tropism interaction term folded into SIMD splat
            int16_t trop = static_cast<int16_t>((ps < 320 ? 1 : -1) * (4 - ((df + dr) >> 2)));
            v128_t vtrop = wasm_i16x8_splat(trop);
            for (int h = 0; h < L1_HALF; h += 8) {
                v128_t vk = wasm_v128_load(kb + h);
                v128_t vp = wasm_v128_load(pb + h);
                v128_t sum = wasm_i16x8_add(vk, vp);
                if (h == 0) sum = wasm_i16x8_add(sum, vtrop);
                wasm_v128_store(dst + h, sum);
            }
        }
    }

    // Initialize quantized int8 affine layers FC1 (256->32), FC2 (32->32), FC3 (32->1)
    for (int o = 0; o < L2_SIZE; o++) {
        net.fc1_bias[o] = static_cast<int32_t>(next_i8(32)) * 16;
        for (int i = 0; i < L1_TOTAL; i++) {
            int8_t w = next_i8(24);
            // Wire positive/negative material channels cleanly into hidden units 0..7
            if (o < 4 && (i < 8)) w = static_cast<int8_t>(42 + next_i8(6));
            if (o < 4 && (i >= L1_HALF && i < L1_HALF + 8)) w = static_cast<int8_t>(-42 + next_i8(6));
            if (o >= 4 && o < 8 && (i >= 8 && i < 16)) w = static_cast<int8_t>(-36 + next_i8(6));
            if (o >= 4 && o < 8 && (i >= L1_HALF + 8 && i < L1_HALF + 16)) w = static_cast<int8_t>(36 + next_i8(6));
            net.fc1_weights[o][i] = w;
        }
    }
    for (int o = 0; o < L3_SIZE; o++) {
        net.fc2_bias[o] = static_cast<int32_t>(next_i8(24)) * 16;
        for (int i = 0; i < L2_SIZE; i++) {
            int8_t w = next_i8(22);
            if (o < 8 && i < 4) w = static_cast<int8_t>(38 + next_i8(6));
            if (o >= 8 && o < 16 && i >= 4 && i < 8) w = static_cast<int8_t>(38 + next_i8(6));
            net.fc2_weights[o][i] = w;
        }
    }
    net.fc3_bias = 12;
    for (int i = 0; i < L3_SIZE; i++) {
        int8_t w = next_i8(18);
        if (i < 8) w = static_cast<int8_t>(36 + next_i8(5));
        else if (i < 16) w = static_cast<int8_t>(-36 + next_i8(5));
        net.fc3_weights[i] = w;
    }
}

void Evaluator::refresh_perspective(const chess::Position &pos, chess::Color persp, int16_t *dst) {
    stats.full_refreshes++;
    // Load feature-transformer biases via SIMD128
    for (int h = 0; h < L1_HALF; h += 8) {
        wasm_v128_store(dst + h, wasm_v128_load(net.ft_bias + h));
    }

    int ksq = pos.king_sq[persp];
    chess::Bitboard non_kings = pos.occ() & ~pos.by_type[chess::KING];
    while (non_kings) {
        int sq = chess::pop_lsb(non_kings);
        chess::Piece p = pos.board[sq];
        int feat = halfkp_index(persp, ksq, p, sq);
        const int16_t *w = &net.ft_weights[static_cast<size_t>(feat) * L1_HALF];
        for (int h = 0; h < L1_HALF; h += 8) {
            v128_t acc = wasm_v128_load(dst + h);
            v128_t fw  = wasm_v128_load(w + h);
            wasm_v128_store(dst + h, wasm_i16x8_add(acc, fw));
        }
    }
}

void Evaluator::reset_for_position(const chess::Position &pos) {
    Accumulator &root = stack[0];
    root.king_sq[0] = static_cast<int8_t>(pos.king_sq[chess::WHITE]);
    root.king_sq[1] = static_cast<int8_t>(pos.king_sq[chess::BLACK]);
    root.dirty.dirty_num = 0;
    refresh_perspective(pos, chess::WHITE, root.v[0]);
    refresh_perspective(pos, chess::BLACK, root.v[1]);
    root.computed[0] = true;
    root.computed[1] = true;
}

void Evaluator::update_perspective(const chess::Position &pos, int ply, chess::Color persp) {
    int c = static_cast<int>(persp);
    if (stack[ply].computed[c]) return;

    // Walk backwards along sparse feature delta stack to find nearest computed ancestor
    // unless our perspective's king moved (which requires a full HalfKP refresh)
    int base = ply;
    bool need_refresh = false;
    while (base > 0 && !stack[base].computed[c]) {
        if (stack[base].king_sq[c] != stack[base - 1].king_sq[c]) {
            need_refresh = true;
            break;
        }
        base--;
    }

    if (need_refresh || !stack[base].computed[c]) {
        refresh_perspective(pos, persp, stack[ply].v[c]);
        stack[ply].computed[c] = true;
        return;
    }

    // Apply sparse feature deltas forward from `base` -> `ply` using SIMD128 i16x8 add/sub!
    int ksq = stack[ply].king_sq[c];
    for (int p = base + 1; p <= ply; p++) {
        const int16_t *src = stack[p - 1].v[c];
        int16_t *dst = stack[p].v[c];
        const chess::DirtyPiece &dp = stack[p].dirty;

        int rem_idx[3], add_idx[3];
        int n_rem = 0, n_add = 0;
        for (int i = 0; i < dp.dirty_num; i++) {
            chess::Piece pc = dp.piece[i];
            if (chess::type_of(pc) == chess::KING) continue;
            if (dp.from[i] >= 0) rem_idx[n_rem++] = halfkp_index(persp, ksq, pc, dp.from[i]);
            if (dp.to[i] >= 0)   add_idx[n_add++] = halfkp_index(persp, ksq, pc, dp.to[i]);
        }

        // Fast fused SIMD128 paths for common cases (1 sub + 1 add = quiet move, 2 sub + 1 add = capture)
        if (n_rem == 1 && n_add == 1) {
            const int16_t *wr0 = &net.ft_weights[static_cast<size_t>(rem_idx[0]) * L1_HALF];
            const int16_t *wa0 = &net.ft_weights[static_cast<size_t>(add_idx[0]) * L1_HALF];
            for (int h = 0; h < L1_HALF; h += 8) {
                v128_t v = wasm_v128_load(src + h);
                v = wasm_i16x8_sub(v, wasm_v128_load(wr0 + h));
                v = wasm_i16x8_add(v, wasm_v128_load(wa0 + h));
                wasm_v128_store(dst + h, v);
            }
        } else if (n_rem == 2 && n_add == 1) {
            const int16_t *wr0 = &net.ft_weights[static_cast<size_t>(rem_idx[0]) * L1_HALF];
            const int16_t *wr1 = &net.ft_weights[static_cast<size_t>(rem_idx[1]) * L1_HALF];
            const int16_t *wa0 = &net.ft_weights[static_cast<size_t>(add_idx[0]) * L1_HALF];
            for (int h = 0; h < L1_HALF; h += 8) {
                v128_t v = wasm_v128_load(src + h);
                v = wasm_i16x8_sub(v, wasm_v128_load(wr0 + h));
                v = wasm_i16x8_sub(v, wasm_v128_load(wr1 + h));
                v = wasm_i16x8_add(v, wasm_v128_load(wa0 + h));
                wasm_v128_store(dst + h, v);
            }
        } else {
            for (int h = 0; h < L1_HALF; h += 8) {
                wasm_v128_store(dst + h, wasm_v128_load(src + h));
            }
            for (int k = 0; k < n_rem; k++) {
                const int16_t *wr = &net.ft_weights[static_cast<size_t>(rem_idx[k]) * L1_HALF];
                for (int h = 0; h < L1_HALF; h += 8) {
                    v128_t v = wasm_i16x8_sub(wasm_v128_load(dst + h), wasm_v128_load(wr + h));
                    wasm_v128_store(dst + h, v);
                }
            }
            for (int k = 0; k < n_add; k++) {
                const int16_t *wa = &net.ft_weights[static_cast<size_t>(add_idx[k]) * L1_HALF];
                for (int h = 0; h < L1_HALF; h += 8) {
                    v128_t v = wasm_i16x8_add(wasm_v128_load(dst + h), wasm_v128_load(wa + h));
                    wasm_v128_store(dst + h, v);
                }
            }
        }
        stack[p].computed[c] = true;
        stats.incremental_updates++;
    }
}

// Quantized int8 dot product of len (multiple of 16) uint8 activations * int8 weights
// using Wasm SIMD128 i32x4.dot_i16x8_s!
static inline int32_t dot_u8_i8_simd(const uint8_t *act, const int8_t *wt, int len) {
    v128_t acc = wasm_i32x4_splat(0);
    for (int i = 0; i < len; i += 16) {
        v128_t va = wasm_v128_load(act + i);
        v128_t vw = wasm_v128_load(wt + i);
        v128_t a_lo = wasm_u16x8_extend_low_u8x16(va);
        v128_t w_lo = wasm_i16x8_extend_low_i8x16(vw);
        v128_t a_hi = wasm_u16x8_extend_high_u8x16(va);
        v128_t w_hi = wasm_i16x8_extend_high_i8x16(vw);
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(a_lo, w_lo));
        acc = wasm_i32x4_add(acc, wasm_i32x4_dot_i16x8(a_hi, w_hi));
    }
    return wasm_i32x4_extract_lane(acc, 0) +
           wasm_i32x4_extract_lane(acc, 1) +
           wasm_i32x4_extract_lane(acc, 2) +
           wasm_i32x4_extract_lane(acc, 3);
}

int32_t Evaluator::forward_affine(const Accumulator &acc, chess::Color stm) const {
    // 1. Clipped ReLU [0, 127] + perspective ordering [stm, ~stm] via SIMD128 narrow
    alignas(16) uint8_t l1_out[L1_TOTAL];
    v128_t vzero = wasm_i16x8_splat(0);
    v128_t v127  = wasm_i16x8_splat(127);

    const int16_t *persp_ptrs[2] = {
        acc.v[static_cast<int>(stm)],
        acc.v[static_cast<int>(~stm)]
    };

    for (int p = 0; p < 2; p++) {
        const int16_t *src = persp_ptrs[p];
        uint8_t *dst = l1_out + p * L1_HALF;
        for (int h = 0; h < L1_HALF; h += 16) {
            v128_t lo = wasm_i16x8_min(wasm_i16x8_max(wasm_v128_load(src + h), vzero), v127);
            v128_t hi = wasm_i16x8_min(wasm_i16x8_max(wasm_v128_load(src + h + 8), vzero), v127);
            wasm_v128_store(dst + h, wasm_u8x16_narrow_i16x8(lo, hi));
        }
    }

    // 2. FC1: 256 -> 32 quantized int8 affine + shift + CReLU [0, 127]
    alignas(16) uint8_t l2_out[L2_SIZE];
    for (int o = 0; o < L2_SIZE; o++) {
        int32_t sum = net.fc1_bias[o] + dot_u8_i8_simd(l1_out, net.fc1_weights[o], L1_TOTAL);
        int32_t act = sum >> 6;
        if (act < 0) act = 0;
        else if (act > 127) act = 127;
        l2_out[o] = static_cast<uint8_t>(act);
    }

    // 3. FC2: 32 -> 32 quantized int8 affine + shift + CReLU [0, 127]
    alignas(16) uint8_t l3_out[L3_SIZE];
    for (int o = 0; o < L3_SIZE; o++) {
        int32_t sum = net.fc2_bias[o] + dot_u8_i8_simd(l2_out, net.fc2_weights[o], L2_SIZE);
        int32_t act = sum >> 6;
        if (act < 0) act = 0;
        else if (act > 127) act = 127;
        l3_out[o] = static_cast<uint8_t>(act);
    }

    // 4. FC3: 32 -> 1 scalar output scaled to centipawns
    int32_t raw = net.fc3_bias + dot_u8_i8_simd(l3_out, net.fc3_weights, L3_SIZE);
    return raw / 16;
}

int32_t Evaluator::evaluate(const chess::Position &pos, int ply) {
    stats.eval_calls++;
    update_perspective(pos, ply, chess::WHITE);
    update_perspective(pos, ply, chess::BLACK);
    return forward_affine(stack[ply], pos.side_to_move);
}

bool Evaluator::verify_incremental_exact(const chess::Position &pos, int ply) {
    update_perspective(pos, ply, chess::WHITE);
    update_perspective(pos, ply, chess::BLACK);
    alignas(16) int16_t fresh[2][L1_HALF];
    refresh_perspective(pos, chess::WHITE, fresh[0]);
    refresh_perspective(pos, chess::BLACK, fresh[1]);

    for (int c = 0; c < 2; c++) {
        for (int h = 0; h < L1_HALF; h++) {
            if (stack[ply].v[c][h] != fresh[c][h]) {
                stats.exact_checks_failed++;
                return false;
            }
        }
    }
    stats.exact_checks_passed++;
    return true;
}

} // namespace nnue
