module spatial_hash;

extern (C) @nogc nothrow:

enum int MAX_PARTICLES = 512;
enum int GRID_NX = 24;
enum int GRID_NY = 16;
enum int NUM_CELLS = GRID_NX * GRID_NY;

struct SpatialHash {
    double min_x;
    double min_y;
    double inv_cell;
    int[NUM_CELLS] head;
    int[MAX_PARTICLES] next;
}

void hash_clear_and_build(SpatialHash* sh, int count, const double* px, const double* py,
                          double min_x, double min_y, double cell_size) {
    sh.min_x = min_x;
    sh.min_y = min_y;
    sh.inv_cell = 1.0 / cell_size;

    for (int c = 0; c < NUM_CELLS; c++) {
        sh.head[c] = -1;
    }

    for (int i = 0; i < count; i++) {
        int gx = cast(int)((px[i] - min_x) * sh.inv_cell);
        int gy = cast(int)((py[i] - min_y) * sh.inv_cell);
        if (gx < 0) gx = 0;
        if (gx >= GRID_NX) gx = GRID_NX - 1;
        if (gy < 0) gy = 0;
        if (gy >= GRID_NY) gy = GRID_NY - 1;
        int cell = gy * GRID_NX + gx;
        sh.next[i] = sh.head[cell];
        sh.head[cell] = i;
    }
}

void hash_cell_coords(const SpatialHash* sh, double x, double y, int* out_gx, int* out_gy) {
    int gx = cast(int)((x - sh.min_x) * sh.inv_cell);
    int gy = cast(int)((y - sh.min_y) * sh.inv_cell);
    if (gx < 0) gx = 0;
    if (gx >= GRID_NX) gx = GRID_NX - 1;
    if (gy < 0) gy = 0;
    if (gy >= GRID_NY) gy = GRID_NY - 1;
    *out_gx = gx;
    *out_gy = gy;
}
