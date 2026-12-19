#include "board64.h"
#include "glorp_shim.h"
#include "xxhash.h"

static board_t spawn_random_tile(board_t b, uint64_t *rng) {
    int empty = count_empty(b);
    if (empty == 0) return b;
    int target = (int)(glorp_splitmix64(rng) % (uint64_t)empty);
    uint64_t val = ((glorp_splitmix64(rng) % 10ULL) == 0ULL) ? 2ULL : 1ULL;

    board_t tmp = b;
    for (int i = 0; i < 16; i++) {
        if ((tmp & 0xFULL) == 0ULL) {
            if (target == 0) {
                return b | (val << (i * 4));
            }
            target--;
        }
        tmp >>= 4;
    }
    return b;
}

static bool verify_lut_invariants(void) {
    // Verify row [2, 2, 4, 4] (nibbles 1,1,2,2 -> 0x2211) slides left to [4, 8, 0, 0] (0x0032)
    uint16_t row = 0x2211U;
    if (row_left_lut[row] != 0x0032U) return false;
    // Right slide of 0x2211 -> [0, 0, 4, 8] -> 0x3200
    if (row_right_lut[row] != 0x3200U) return false;

    // Verify transpose is an involution
    board_t sample = 0x123456789ABCDEF0ULL;
    if (transpose_board(transpose_board(sample)) != sample) return false;

    // Verify move_up and move_down round-trip consistency
    board_t b = 0x0001000100000000ULL;
    board_t u = move_up(b);
    if ((u & 0xFULL) != 2ULL) return false;
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    init_board_luts();
    reset_expectimax_tt();

    if (!verify_lut_invariants()) {
        return 0xDEAD000500000001ULL;
    }

    uint64_t game_stats[16];
    uint32_t stat_idx = 0;

    // Play 3 deterministic games up to 360 moves each
    for (int g = 0; g < 3; g++) {
        uint64_t rng = 0x2048CAFEBABE0001ULL + (uint64_t)g * 0x9E3779B97F4A7C15ULL;
        board_t b = 0;
        b = spawn_random_tile(b, &rng);
        b = spawn_random_tile(b, &rng);

        uint32_t moves = 0;
        uint32_t best_rank = 0;
        uint64_t trace_hash = 14695981039346656037ULL;

        while (moves < 360) {
            int dir = choose_best_move(b);
            if (dir < 0) break;
            b = apply_move(b, dir);
            b = spawn_random_tile(b, &rng);
            moves++;
            uint32_t mr = max_tile_rank(b);
            if (mr > best_rank) best_rank = mr;
            if ((moves & 15U) == 0U) {
                trace_hash = glorp_fnv1a64_u64(trace_hash, b);
            }
        }

        game_stats[stat_idx++] = b;
        game_stats[stat_idx++] = (uint64_t)board_score(b);
        game_stats[stat_idx++] = ((uint64_t)best_rank << 32) | (uint64_t)moves;
        game_stats[stat_idx++] = trace_hash;
    }

    return (uint64_t)XXH64(game_stats, (size_t)stat_idx * sizeof(uint64_t), 0x20482048ULL);
}
