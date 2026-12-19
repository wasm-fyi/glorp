#include "caves.h"
#include "glorp_shim.h"

static uint64_t xorshift64(uint64_t *state) {
    uint64_t x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    return x;
}

CaveGrid *cave_create(int32_t w, int32_t h) {
    size_t n = (size_t)w * (size_t)h;
    CaveGrid *g = (CaveGrid *)glorp_malloc(sizeof(CaveGrid));
    g->w = w;
    g->h = h;
    g->front = (uint8_t *)glorp_malloc(n);
    g->back = (uint8_t *)glorp_malloc(n);
    g->region = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    g->queue = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    g->parent = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    g->dist = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    g->initial_regions = 0;
    g->tunnels_carved = 0;
    g->floor_tiles = 0;
    return g;
}

void cave_seed(CaveGrid *g, uint64_t seed, uint32_t wall_pct) {
    uint64_t rng = seed ? seed : 0x9E3779B97F4A7C15ULL;
    for (int32_t y = 0; y < g->h; y++) {
        for (int32_t x = 0; x < g->w; x++) {
            int32_t idx = y * g->w + x;
            if (x == 0 || y == 0 || x == g->w - 1 || y == g->h - 1) {
                g->front[idx] = TILE_WALL;
            } else {
                uint32_t r = (uint32_t)(xorshift64(&rng) % 100ULL);
                g->front[idx] = (r < wall_pct) ? TILE_WALL : TILE_FLOOR;
            }
            g->back[idx] = g->front[idx];
        }
    }
}

static int count_walls_radius(const CaveGrid *g, int32_t cx, int32_t cy, int32_t radius) {
    int count = 0;
    for (int32_t dy = -radius; dy <= radius; dy++) {
        int32_t yy = cy + dy;
        for (int32_t dx = -radius; dx <= radius; dx++) {
            if (dx == 0 && dy == 0) continue;
            int32_t xx = cx + dx;
            if (xx < 0 || xx >= g->w || yy < 0 || yy >= g->h) {
                count++;
            } else if (g->front[yy * g->w + xx] == TILE_WALL) {
                count++;
            }
        }
    }
    return count;
}

void cave_step_ca(CaveGrid *g, int use_two_ring) {
    for (int32_t y = 0; y < g->h; y++) {
        for (int32_t x = 0; x < g->w; x++) {
            int32_t idx = y * g->w + x;
            if (x == 0 || y == 0 || x == g->w - 1 || y == g->h - 1) {
                g->back[idx] = TILE_WALL;
                continue;
            }
            int r1 = count_walls_radius(g, x, y, 1);
            if (use_two_ring) {
                int r2 = count_walls_radius(g, x, y, 2);
                /* Classic 4-5 + 2-ring fill rule */
                g->back[idx] = (r1 >= 5 || r2 <= 2) ? TILE_WALL : TILE_FLOOR;
            } else {
                /* 4-5 survival/birth smoothing */
                if (g->front[idx] == TILE_WALL) {
                    g->back[idx] = (r1 >= 4) ? TILE_WALL : TILE_FLOOR;
                } else {
                    g->back[idx] = (r1 >= 5) ? TILE_WALL : TILE_FLOOR;
                }
            }
        }
    }
    uint8_t *tmp = g->front;
    g->front = g->back;
    g->back = tmp;
}

int32_t cave_label_regions(CaveGrid *g, int32_t min_pocket_size) {
    int32_t total = g->w * g->h;
    for (int32_t i = 0; i < total; i++) {
        g->region[i] = -1;
    }

    static const int32_t dx[4] = {1, -1, 0, 0};
    static const int32_t dy[4] = {0, 0, 1, -1};

    int32_t num_regions = 0;
    int32_t floor_total = 0;

    for (int32_t i = 0; i < total; i++) {
        if (g->front[i] == TILE_WALL || g->region[i] >= 0) continue;

        int32_t rid = num_regions++;
        int32_t head = 0;
        int32_t tail = 0;
        g->region[i] = rid;
        g->queue[tail++] = i;

        while (head < tail) {
            int32_t cur = g->queue[head++];
            int32_t cx = cur % g->w;
            int32_t cy = cur / g->w;
            for (int k = 0; k < 4; k++) {
                int32_t nx = cx + dx[k];
                int32_t ny = cy + dy[k];
                if (nx < 0 || nx >= g->w || ny < 0 || ny >= g->h) continue;
                int32_t ni = ny * g->w + nx;
                if (g->front[ni] != TILE_WALL && g->region[ni] < 0) {
                    g->region[ni] = rid;
                    g->queue[tail++] = ni;
                }
            }
        }

        if (min_pocket_size > 0 && tail < min_pocket_size) {
            /* Fill tiny isolated pockets into solid rock */
            for (int32_t k = 0; k < tail; k++) {
                int32_t cell = g->queue[k];
                g->front[cell] = TILE_WALL;
                g->region[cell] = -1;
            }
            num_regions--;
        } else {
            floor_total += tail;
        }
    }

    g->initial_regions = num_regions;
    g->floor_tiles = floor_total;
    return num_regions;
}

static void carve_brush(CaveGrid *g, int32_t cx, int32_t cy, int32_t main_id) {
    for (int32_t dy = 0; dy <= 1; dy++) {
        for (int32_t dx = 0; dx <= 1; dx++) {
            int32_t x = cx + dx;
            int32_t y = cy + dy;
            if (x <= 0 || x >= g->w - 1 || y <= 0 || y >= g->h - 1) continue;
            int32_t idx = y * g->w + x;
            if (g->front[idx] == TILE_WALL) {
                g->front[idx] = TILE_TUNNEL;
                g->region[idx] = main_id;
                g->floor_tiles++;
            }
        }
    }
}

int32_t cave_connect_pockets_bfs(CaveGrid *g) {
    int32_t total = g->w * g->h;
    int32_t num_regions = cave_label_regions(g, 12);
    if (num_regions <= 1) return num_regions;

    /* Find largest cavern component */
    int32_t counts[256];
    int32_t capped = num_regions < 256 ? num_regions : 256;
    for (int32_t r = 0; r < capped; r++) counts[r] = 0;
    for (int32_t i = 0; i < total; i++) {
        int32_t r = g->region[i];
        if (r >= 0 && r < capped) counts[r]++;
    }
    int32_t main_id = 0;
    for (int32_t r = 1; r < capped; r++) {
        if (counts[r] > counts[main_id]) main_id = r;
    }

    static const int32_t dx[4] = {1, -1, 0, 0};
    static const int32_t dy[4] = {0, 0, 1, -1};
    int32_t tunnels = 0;

    /* Multi-source BFS from main_id until all isolated pockets are merged */
    for (int iter = 0; iter < num_regions; iter++) {
        int32_t head = 0;
        int32_t tail = 0;
        for (int32_t i = 0; i < total; i++) {
            g->dist[i] = -1;
            g->parent[i] = -1;
            if (g->region[i] == main_id) {
                g->dist[i] = 0;
                g->queue[tail++] = i;
            }
        }

        int32_t hit_cell = -1;
        while (head < tail) {
            int32_t cur = g->queue[head++];
            int32_t cx = cur % g->w;
            int32_t cy = cur / g->w;
            int32_t cd = g->dist[cur];

            for (int k = 0; k < 4; k++) {
                int32_t nx = cx + dx[k];
                int32_t ny = cy + dy[k];
                if (nx <= 0 || nx >= g->w - 1 || ny <= 0 || ny >= g->h - 1) continue;
                int32_t ni = ny * g->w + nx;
                if (g->dist[ni] >= 0) continue;

                g->dist[ni] = cd + 1;
                g->parent[ni] = cur;
                if (g->region[ni] >= 0 && g->region[ni] != main_id) {
                    hit_cell = ni;
                    break;
                }
                g->queue[tail++] = ni;
            }
            if (hit_cell >= 0) break;
        }

        if (hit_cell < 0) break;

        int32_t target_rid = g->region[hit_cell];
        /* Carve shortest tunnel back along parent pointers */
        int32_t trace = hit_cell;
        while (trace >= 0 && g->region[trace] != main_id) {
            carve_brush(g, trace % g->w, trace / g->w, main_id);
            trace = g->parent[trace];
        }
        /* Merge target pocket into main_id */
        for (int32_t i = 0; i < total; i++) {
            if (g->region[i] == target_rid) {
                g->region[i] = main_id;
            }
        }
        tunnels++;
    }

    g->tunnels_carved = tunnels;
    return cave_label_regions(g, 0);
}
