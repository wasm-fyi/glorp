#include "bitboard.hpp"
#include <wasm_simd128.h>

namespace c4 {

bool Position::alignment(uint64_t pos) {
    // Horizontal
    uint64_t m = pos & (pos >> (HEIGHT + 1));
    if (m & (m >> (2 * (HEIGHT + 1)))) return true;

    // Diagonal 1
    m = pos & (pos >> HEIGHT);
    if (m & (m >> (2 * HEIGHT))) return true;

    // Diagonal 2
    m = pos & (pos >> (HEIGHT + 2));
    if (m & (m >> (2 * (HEIGHT + 2)))) return true;

    // Vertical
    m = pos & (pos >> 1);
    if (m & (m >> 2)) return true;

    return false;
}

uint64_t Position::compute_winning_position(uint64_t pos, uint64_t mask) {
    // Vertical
    uint64_t r = (pos << 1) & (pos << 2) & (pos << 3);

    // Horizontal
    uint64_t p = (pos << (HEIGHT + 1)) & (pos << (2 * (HEIGHT + 1)));
    r |= p & (pos << (3 * (HEIGHT + 1)));
    r |= p & (pos >> (HEIGHT + 1));
    p = (pos >> (HEIGHT + 1)) & (pos >> (2 * (HEIGHT + 1)));
    r |= p & (pos << (HEIGHT + 1));
    r |= p & (pos >> (3 * (HEIGHT + 1)));

    // Diagonal 1 (HEIGHT)
    p = (pos << HEIGHT) & (pos << (2 * HEIGHT));
    r |= p & (pos << (3 * HEIGHT));
    r |= p & (pos >> HEIGHT);
    p = (pos >> HEIGHT) & (pos >> (2 * HEIGHT));
    r |= p & (pos << HEIGHT);
    r |= p & (pos >> (3 * HEIGHT));

    // Diagonal 2 (HEIGHT + 2)
    p = (pos << (HEIGHT + 2)) & (pos << (2 * (HEIGHT + 2)));
    r |= p & (pos << (3 * (HEIGHT + 2)));
    r |= p & (pos >> (HEIGHT + 2));
    p = (pos >> (HEIGHT + 2)) & (pos >> (2 * (HEIGHT + 2)));
    r |= p & (pos << (HEIGHT + 2));
    r |= p & (pos >> (3 * (HEIGHT + 2)));

    return r & (BOARD_MASK ^ mask);
}

uint64_t Position::possible_non_losing_moves() const {
    uint64_t possible_mask = possible();
    uint64_t opponent_win = opponent_winning_position();
    uint64_t forced_moves = possible_mask & opponent_win;
    if (forced_moves) {
        if (forced_moves & (forced_moves - 1)) {
            return 0; // Multiple immediate threats: opponent wins on next turn.
        }
        possible_mask = forced_moves;
    }
    return possible_mask & ~(opponent_win >> 1);
}

int Position::move_score(uint64_t move) const {
    uint64_t new_wins = compute_winning_position(current_position | move, mask);
    int threat_count = __builtin_popcountll(new_wins);

    // Odd/even zugzwang bonus:
    // First player (even moves) favors threats on ODD_ROW_MASK (0-indexed rows 0,2,4).
    // Second player (odd moves) favors threats on EVEN_ROW_MASK (0-indexed rows 1,3,5).
    uint64_t favorable_mask = ((moves & 1u) == 0) ? ODD_ROW_MASK : EVEN_ROW_MASK;
    int zugzwang_threats = __builtin_popcountll(new_wins & favorable_mask);

    // Also reward blocking opponent's potential threat square directly.
    uint64_t opp_wins = compute_winning_position(current_position ^ mask, mask);
    int block_bonus = (opp_wins & move) ? 4 : 0;

    return threat_count * 8 + zugzwang_threats * 5 + block_bonus;
}

uint64_t Position::key3() const {
    auto partial_key3 = [&](uint64_t k, int col) -> uint64_t {
        uint64_t pos = uint64_t(1) << (col * (HEIGHT + 1));
        while (pos & mask) {
            k *= 3;
            k += (pos & current_position) ? 1 : 2;
            pos <<= 1;
        }
        return k * 3;
    };

    uint64_t key_fwd = 0;
    for (int i = 0; i < WIDTH; ++i) {
        key_fwd = partial_key3(key_fwd, i);
    }
    uint64_t key_rev = 0;
    for (int i = WIDTH - 1; i >= 0; --i) {
        key_rev = partial_key3(key_rev, i);
    }
    return key_fwd < key_rev ? (key_fwd / 3) : (key_rev / 3);
}

Position Position::mirrored() const {
    Position res;
    res.moves = moves;
    for (int c = 0; c < WIDTH; ++c) {
        int mc = WIDTH - 1 - c;
        uint64_t cm = (mask >> (c * (HEIGHT + 1))) & ((uint64_t(1) << HEIGHT) - 1);
        uint64_t cp = (current_position >> (c * (HEIGHT + 1))) & ((uint64_t(1) << HEIGHT) - 1);
        res.mask |= cm << (mc * (HEIGHT + 1));
        res.current_position |= cp << (mc * (HEIGHT + 1));
    }
    return res;
}

unsigned int Position::play_seq(const char* seq) {
    unsigned int i = 0;
    for (; seq[i] != '\0'; ++i) {
        int col = seq[i] - '1';
        if (col < 0 || col >= WIDTH || !can_play(col)) return i;
        if (alignment(current_position ^ mask)) return i;
        play_col(col);
    }
    return i;
}

} // namespace c4
