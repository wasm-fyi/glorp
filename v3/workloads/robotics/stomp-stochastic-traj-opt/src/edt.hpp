#ifndef STOMP_EDT_HPP
#define STOMP_EDT_HPP

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include <wasm_simd128.h>

namespace stomp {

static constexpr int32_t GRID_X = 32;
static constexpr int32_t GRID_Y = 32;
static constexpr int32_t GRID_Z = 24;
static constexpr int32_t GRID_SIZE = GRID_X * GRID_Y * GRID_Z;

struct EdtGrid {
    float origin[3];
    float voxel_size;
    float *dist; /* signed-ish distance: 0 inside obstacles, >0 outside */
};

void build_workspace_edt(EdtGrid &g);
float sample_edt_clearance(const EdtGrid &g, float x, float y, float z);

} // namespace stomp

#endif
