#include "board64.h"

uint16_t row_left_lut[65536];
uint16_t row_right_lut[65536];
uint64_t col_up_lut[65536];
uint64_t col_down_lut[65536];
uint32_t row_score_lut[65536];
int32_t  row_heur_lut[65536];

static uint16_t reverse_row(uint16_t r) {
    return (uint16_t)(((r >> 12) & 0xF) |
                      ((r >> 4)  & 0xF0) |
                      ((r << 4)  & 0xF00) |
                      ((r << 12) & 0xF000));
}

static uint64_t unpack_col(uint16_t row) {
    uint64_t t = (uint64_t)row;
    return ((t & 0x000FULL) << 0)  |
           ((t & 0x00F0ULL) << 12) |
           ((t & 0x0F00ULL) << 24) |
           ((t & 0xF000ULL) << 36);
}

static uint16_t slide_row_left(uint16_t raw, uint32_t *out_score) {
    uint8_t line[4];
    line[0] = (uint8_t)((raw >> 0) & 0xF);
    line[1] = (uint8_t)((raw >> 4) & 0xF);
    line[2] = (uint8_t)((raw >> 8) & 0xF);
    line[3] = (uint8_t)((raw >> 12) & 0xF);

    uint32_t score = 0;
    for (int i = 0; i < 4; i++) {
        uint8_t r = line[i];
        if (r >= 2) {
            score += (r - 1U) * (1U << r);
        }
    }
    *out_score = score;

    for (int i = 0; i < 3; i++) {
        int j = i + 1;
        while (j < 4 && line[j] == 0) j++;
        if (j == 4) break;
        if (line[i] == 0) {
            line[i] = line[j];
            line[j] = 0;
            i--;
        } else if (line[i] == line[j]) {
            if (line[i] < 15) {
                line[i]++;
            }
            line[j] = 0;
        }
    }

    return (uint16_t)((line[0]) | (line[1] << 4) | (line[2] << 8) | (line[3] << 12));
}

static int32_t eval_row_heuristic(uint16_t raw) {
    uint8_t line[4];
    line[0] = (uint8_t)((raw >> 0) & 0xF);
    line[1] = (uint8_t)((raw >> 4) & 0xF);
    line[2] = (uint8_t)((raw >> 8) & 0xF);
    line[3] = (uint8_t)((raw >> 12) & 0xF);

    int32_t sum = 0;
    int32_t empty = 0;
    int32_t merges = 0;
    int32_t prev = 0;
    int32_t counter = 0;

    for (int i = 0; i < 4; i++) {
        int32_t rank = (int32_t)line[i];
        sum += rank * rank * rank; // Superlinear tile-rank reward
        if (rank == 0) {
            empty++;
        } else {
            if (prev == rank) {
                counter++;
            } else if (counter > 0) {
                merges += 1 + counter;
                counter = 0;
            }
            prev = rank;
        }
    }
    if (counter > 0) {
        merges += 1 + counter;
    }

    int32_t mono_left = 0;
    int32_t mono_right = 0;
    for (int i = 1; i < 4; i++) {
        int32_t a = (int32_t)line[i - 1];
        int32_t b = (int32_t)line[i];
        int32_t pa = a * a * a;
        int32_t pb = b * b * b;
        if (a > b) {
            mono_left += pa - pb;
        } else {
            mono_right += pb - pa;
        }
    }
    int32_t mono = mono_left < mono_right ? mono_left : mono_right;

    // Corner-monotonicity + empty cells + merge potential - tile sum penalty
    return 200000 + empty * 27000 + merges * 70000 - mono * 47 - sum * 11;
}

void init_board_luts(void) {
    for (uint32_t row = 0; row < 65536U; row++) {
        uint16_t r = (uint16_t)row;
        uint32_t score = 0;
        uint16_t left = slide_row_left(r, &score);
        row_left_lut[row] = left;
        row_score_lut[row] = score;
        row_heur_lut[row] = eval_row_heuristic(r);

        uint16_t rev = reverse_row(r);
        uint32_t dummy_score = 0;
        uint16_t rev_left = slide_row_left(rev, &dummy_score);
        uint16_t right = reverse_row(rev_left);
        row_right_lut[row] = right;

        col_up_lut[row] = unpack_col(left);
        col_down_lut[row] = unpack_col(right);
    }
}
