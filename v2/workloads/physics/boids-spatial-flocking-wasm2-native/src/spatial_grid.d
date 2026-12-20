module spatial_grid;

import vec_math;

extern(C) @nogc nothrow:

enum uint MAX_BOIDS = 2048;
enum uint HASH_BUCKETS = 4096;
enum uint HASH_MASK = HASH_BUCKETS - 1;

struct SpatialGrid {
    int[HASH_BUCKETS] head;
    int[MAX_BOIDS] next;
    int[MAX_BOIDS] cell_x;
    int[MAX_BOIDS] cell_y;
    int[MAX_BOIDS] cell_z;
    float inv_cell_size;
}

pragma(inline, true)
uint hash_cell(int cx, int cy, int cz) {
    uint ux = cast(uint)cx * 73856093u;
    uint uy = cast(uint)cy * 19349663u;
    uint uz = cast(uint)cz * 83492791u;
    return (ux ^ uy ^ uz) & HASH_MASK;
}

void grid_init(SpatialGrid* g, float cell_size) {
    g.inv_cell_size = 1.0f / cell_size;
    for (uint i = 0; i < HASH_BUCKETS; i++) {
        g.head[i] = -1;
    }
    for (uint i = 0; i < MAX_BOIDS; i++) {
        g.next[i] = -1;
    }
}

void grid_rebuild(SpatialGrid* g, const(Vec3)* pos, uint count) {
    for (uint i = 0; i < HASH_BUCKETS; i++) {
        g.head[i] = -1;
    }
    float inv = g.inv_cell_size;
    for (uint i = 0; i < count; i++) {
        int cx = fast_floori(pos[i].x * inv);
        int cy = fast_floori(pos[i].y * inv);
        int cz = fast_floori(pos[i].z * inv);
        g.cell_x[i] = cx;
        g.cell_y[i] = cy;
        g.cell_z[i] = cz;
        uint b = hash_cell(cx, cy, cz);
        g.next[i] = g.head[b];
        g.head[b] = cast(int)i;
    }
}
