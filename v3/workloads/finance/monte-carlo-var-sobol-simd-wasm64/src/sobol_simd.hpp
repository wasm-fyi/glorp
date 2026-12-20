#pragma once

#include <stdint.h>

namespace glorp::qmc {

constexpr int SOBOL_DIMS = 16;
constexpr int SOBOL_BITS = 32;

struct SobolTable {
    uint32_t dir[SOBOL_DIMS][SOBOL_BITS];
};

// Initialize 16-dimensional Joe-Kuo Sobol direction numbers
void init_sobol_table(SobolTable &tbl);

// Generate 4 consecutive Sobol points (indices idx, idx+1, idx+2, idx+3) across all 16 dims,
// then apply 4-lane SIMD128 Box-Muller transform producing 4-lane standard normals Z[dim][lane].
// out_z must hold [SOBOL_DIMS][4] floats (16-byte aligned).
void sobol_box_muller_4x(const SobolTable &tbl, uint32_t base_idx,
                         const uint32_t state[SOBOL_DIMS], float *out_z);

// Advance scalar Gray-code Sobol state by 1 step (returning state at index n -> n+1)
void sobol_step_gray(const SobolTable &tbl, uint32_t next_index, uint32_t state[SOBOL_DIMS]);

} // namespace glorp::qmc
