module spatial_hash;

import core.simd;
import vec3;

@nogc nothrow:

enum size_t MAX_GRAINS = 768;
enum size_t GRID_BUCKETS = 4096;
enum size_t GRID_MASK = GRID_BUCKETS - 1;

struct SpatialHashGrid {
    int[GRID_BUCKETS] cellHead;
    int[MAX_GRAINS] nextGrain;
    short[MAX_GRAINS] cellX;
    short[MAX_GRAINS] cellY;
    short[MAX_GRAINS] cellZ;
    float invCellSize;
}

// 3x3x3 signed neighbor offsets (exercises Wasm sign-extension i32.extend8_s)
static immutable byte[27] DX = [
    -1,  0,  1, -1,  0,  1, -1,  0,  1,
    -1,  0,  1, -1,  0,  1, -1,  0,  1,
    -1,  0,  1, -1,  0,  1, -1,  0,  1
];
static immutable byte[27] DY = [
    -1, -1, -1,  0,  0,  0,  1,  1,  1,
    -1, -1, -1,  0,  0,  0,  1,  1,  1,
    -1, -1, -1,  0,  0,  0,  1,  1,  1
];
static immutable byte[27] DZ = [
    -1, -1, -1, -1, -1, -1, -1, -1, -1,
     0,  0,  0,  0,  0,  0,  0,  0,  0,
     1,  1,  1,  1,  1,  1,  1,  1,  1
];

pragma(inline, true)
uint hashCell(int cx, int cy, int cz) {
    uint h = cast(uint)(cx * 73856093) ^ cast(uint)(cy * 19349663) ^ cast(uint)(cz * 83492791);
    return h & cast(uint) GRID_MASK;
}

void rebuildGrid(SpatialHashGrid* grid, const(float4)* pos, size_t nGrains, float cellSize) {
    grid.invCellSize = 1.0f / cellSize;
    for (size_t b = 0; b < GRID_BUCKETS; ++b) {
        grid.cellHead[b] = -1;
    }
    const float inv = grid.invCellSize;
    for (size_t i = 0; i < nGrains; ++i) {
        float4 p = pos[i];
        short cx = cast(short) floorToInt(p[0] * inv);
        short cy = cast(short) floorToInt(p[1] * inv);
        short cz = cast(short) floorToInt(p[2] * inv);
        grid.cellX[i] = cx;
        grid.cellY[i] = cy;
        grid.cellZ[i] = cz;
        uint bucket = hashCell(cast(int) cx, cast(int) cy, cast(int) cz);
        grid.nextGrain[i] = grid.cellHead[bucket];
        grid.cellHead[bucket] = cast(int) i;
    }
}
