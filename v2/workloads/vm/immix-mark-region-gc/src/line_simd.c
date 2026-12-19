#include <wasm_simd128.h>
#include <stdint.h>
#include <string.h>

// Scan 256 line-mark bytes (16 lines per simd128 iteration) to find the next contiguous
// run of unmarked (0) lines starting at >= start_line.
// Returns 1 if a hole [out_start, out_end) was found, 0 if no free lines remain.
int32_t simd_find_next_hole(
    const uint8_t* line_marks,
    uint32_t start_line,
    uint32_t num_lines,
    uint32_t* out_start,
    uint32_t* out_end
) {
    const v128_t v_zero = wasm_i8x16_const_splat(0);
    uint32_t i = start_line;
    uint32_t hole_start = num_lines;

    // Align to 16-byte chunk boundary if needed by handling prefix scalar
    while (i < num_lines && (i & 15u) != 0) {
        if (line_marks[i] == 0) {
            hole_start = i;
            break;
        }
        i++;
    }

    if (hole_start == num_lines) {
        for (; i + 16 <= num_lines; i += 16) {
            v128_t v = wasm_v128_load(&line_marks[i]);
            v128_t eq0 = wasm_i8x16_eq(v, v_zero);
            uint32_t mask = (uint32_t)wasm_i8x16_bitmask(eq0);
            if (mask != 0) {
                uint32_t lane = (uint32_t)__builtin_ctz(mask);
                hole_start = i + lane;
                break;
            }
        }
        if (hole_start == num_lines) {
            for (; i < num_lines; ++i) {
                if (line_marks[i] == 0) {
                    hole_start = i;
                    break;
                }
            }
        }
    }

    if (hole_start >= num_lines) {
        return 0;
    }

    // Now scan forward via simd128 to find end of contiguous unmarked run
    uint32_t j = hole_start + 1;
    while (j < num_lines && (j & 15u) != 0) {
        if (line_marks[j] != 0) {
            *out_start = hole_start;
            *out_end = j;
            return 1;
        }
        j++;
    }

    for (; j + 16 <= num_lines; j += 16) {
        v128_t v = wasm_v128_load(&line_marks[j]);
        v128_t eq0 = wasm_i8x16_eq(v, v_zero);
        uint32_t mask = (uint32_t)wasm_i8x16_bitmask(eq0);
        if (mask != 0xFFFFu) {
            uint32_t non_zero_mask = (~mask) & 0xFFFFu;
            uint32_t lane = (uint32_t)__builtin_ctz(non_zero_mask);
            *out_start = hole_start;
            *out_end = j + lane;
            return 1;
        }
    }

    for (; j < num_lines; ++j) {
        if (line_marks[j] != 0) {
            *out_start = hole_start;
            *out_end = j;
            return 1;
        }
    }

    *out_start = hole_start;
    *out_end = num_lines;
    return 1;
}

// Counts marked lines and contiguous hole count in one simd128 sweep
void simd_summarize_block_lines(
    const uint8_t* line_marks,
    uint32_t num_lines,
    uint32_t* out_marked,
    uint32_t* out_holes
) {
    const v128_t v_zero = wasm_i8x16_const_splat(0);
    uint32_t marked = 0;
    uint32_t holes = 0;
    uint8_t prev_free = 0;

    for (uint32_t i = 0; i + 16 <= num_lines; i += 16) {
        v128_t v = wasm_v128_load(&line_marks[i]);
        v128_t eq0 = wasm_i8x16_eq(v, v_zero);
        uint32_t free_mask = (uint32_t)wasm_i8x16_bitmask(eq0) & 0xFFFFu;
        uint32_t free_cnt = (uint32_t)__builtin_popcount(free_mask);
        marked += 16u - free_cnt;

        // Count 0->1 transitions across the 16 bits, accounting for prev_free
        uint32_t shifted = (free_mask << 1) | (uint32_t)prev_free;
        uint32_t starts = free_mask & (~shifted) & 0xFFFFu;
        holes += (uint32_t)__builtin_popcount(starts);
        prev_free = (uint8_t)((free_mask >> 15) & 1u);
    }
    *out_marked = marked;
    *out_holes = holes;
}

void immix_zero_lines(uint8_t* line_marks, uint32_t num_lines) {
    memset(line_marks, 0, num_lines);
}

void immix_copy_bytes(void* dst, const void* src, uint32_t n) {
    memcpy(dst, src, n);
}
