#pragma once

#include <stdint.h>

namespace c4 {

constexpr int WIDTH = 7;
constexpr int HEIGHT = 6;
constexpr int MIN_SCORE = -(WIDTH * HEIGHT) / 2 + 3;
constexpr int MAX_SCORE = (WIDTH * HEIGHT + 1) / 2 - 3;

constexpr uint64_t bottom_mask_col(int col) {
    return uint64_t(1) << (col * (HEIGHT + 1));
}

constexpr uint64_t top_mask_col(int col) {
    return uint64_t(1) << (col * (HEIGHT + 1) + (HEIGHT - 1));
}

constexpr uint64_t column_mask(int col) {
    return ((uint64_t(1) << HEIGHT) - 1) << (col * (HEIGHT + 1));
}

constexpr uint64_t make_bottom_mask() {
    uint64_t m = 0;
    for (int c = 0; c < WIDTH; ++c) m |= bottom_mask_col(c);
    return m;
}

constexpr uint64_t BOTTOM_MASK = make_bottom_mask();
constexpr uint64_t BOARD_MASK = BOTTOM_MASK * ((uint64_t(1) << HEIGHT) - 1);

// Odd rows (0-indexed rows 0, 2, 4) and even rows (0-indexed rows 1, 3, 5) across all columns.
constexpr uint64_t make_parity_mask(int parity) {
    uint64_t m = 0;
    for (int c = 0; c < WIDTH; ++c) {
        for (int r = parity; r < HEIGHT; r += 2) {
            m |= uint64_t(1) << (c * (HEIGHT + 1) + r);
        }
    }
    return m;
}

constexpr uint64_t ODD_ROW_MASK = make_parity_mask(0);  // 1st, 3rd, 5th rows (First player favorable)
constexpr uint64_t EVEN_ROW_MASK = make_parity_mask(1); // 2nd, 4th, 6th rows (Second player favorable)

class Position {
public:
    uint64_t current_position = 0;
    uint64_t mask = 0;
    unsigned int moves = 0;

    bool can_play(int col) const {
        return (mask & top_mask_col(col)) == 0;
    }

    void play(uint64_t move) {
        current_position ^= mask;
        mask |= move;
        ++moves;
    }

    void play_col(int col) {
        play((mask + bottom_mask_col(col)) & column_mask(col));
    }

    uint64_t key() const {
        return current_position + mask;
    }

    uint64_t key3() const;

    bool can_win_next() const {
        return (winning_position() & possible()) != 0;
    }

    uint64_t winning_position() const {
        return compute_winning_position(current_position, mask);
    }

    uint64_t opponent_winning_position() const {
        return compute_winning_position(current_position ^ mask, mask);
    }

    uint64_t possible() const {
        return (mask + BOTTOM_MASK) & BOARD_MASK;
    }

    uint64_t possible_non_losing_moves() const;
    int move_score(uint64_t move) const;
    Position mirrored() const;

    static bool alignment(uint64_t pos);
    static uint64_t compute_winning_position(uint64_t pos, uint64_t mask);
    unsigned int play_seq(const char* seq);
};

} // namespace c4
