#include "cbs.h"
#include "glorp_shim.h"

static void compute_goal_heuristics(WarehouseMap *map) {
    int queue[MAP_CELLS];
    const int dx[4] = {1, -1, 0, 0};
    const int dy[4] = {0, 0, 1, -1};

    for (int a = 0; a < map->num_agents; a++) {
        for (int c = 0; c < MAP_CELLS; c++) map->h_dist[a][c] = 0xFFFFu;
        int g = map->goals[a];
        map->h_dist[a][g] = 0;
        int head = 0, tail = 0;
        queue[tail++] = g;
        while (head < tail) {
            int cur = queue[head++];
            int cx = cur % MAP_W;
            int cy = cur / MAP_W;
            uint16_t nd = (uint16_t)(map->h_dist[a][cur] + 1);
            for (int d = 0; d < 4; d++) {
                int nx = cx + dx[d];
                int ny = cy + dy[d];
                if (nx < 0 || nx >= MAP_W || ny < 0 || ny >= MAP_H) continue;
                int nc = ny * MAP_W + nx;
                if (map->blocked[nc]) continue;
                if (map->h_dist[a][nc] > nd) {
                    map->h_dist[a][nc] = nd;
                    queue[tail++] = nc;
                }
            }
        }
    }
}

static inline int cell_xy(int x, int y) { return y * MAP_W + x; }

void warehouse_build_scenario(int scenario_id, WarehouseMap *map) {
    map->width = MAP_W;
    map->height = MAP_H;
    for (int i = 0; i < MAP_CELLS; i++) map->blocked[i] = 0;

    /* Build warehouse shelving racks with narrow 1-cell aisles and passing pockets */
    for (int y = 2; y <= 12; y++) {
        for (int x = 2; x <= 20; x++) {
            /* Cross-aisles at y == 7 and x == 11 */
            if (y == 7 || x == 11) continue;
            /* Vertical shelf columns at x = 3, 6, 9, 13, 16, 19 with passing alcoves at y = 4, 10 */
            if (x == 3 || x == 6 || x == 9 || x == 13 || x == 16 || x == 19) {
                if (y != 4 && y != 10) {
                    map->blocked[cell_xy(x, y)] = 1;
                }
            }
        }
    }

    if (scenario_id == 0) {
        /* 20 AGVs crossing narrow aisles in bidirectional pairs */
        map->num_agents = 20;
        int pairs[20][4] = {
            { 1,  1, 21, 13}, {21, 13,  1,  1},
            { 1, 13, 21,  1}, {21,  1,  1, 13},
            { 4,  1,  4, 13}, { 4, 13,  4,  1},
            { 7,  1,  7, 13}, { 7, 13,  7,  1},
            {10,  1, 10, 13}, {10, 13, 10,  1},
            {12,  1, 12, 13}, {12, 13, 12,  1},
            {14,  1, 14, 13}, {14, 13, 14,  1},
            {17,  1, 17, 13}, {17, 13, 17,  1},
            { 1,  7, 21,  7}, {21,  7,  1,  7},
            {11,  1, 11, 13}, {11, 13, 11,  1}
        };
        for (int a = 0; a < 20; a++) {
            map->starts[a] = cell_xy(pairs[a][0], pairs[a][1]);
            map->goals[a]  = cell_xy(pairs[a][2], pairs[a][3]);
        }
    } else if (scenario_id == 1) {
        /* 24 AGVs with asymmetric congestion around central cross-aisle */
        map->num_agents = 24;
        int pairs[24][4] = {
            { 0,  6, 22,  8}, {22,  6,  0,  8},
            { 0,  8, 22,  6}, {22,  8,  0,  6},
            { 2,  0, 20, 14}, {20, 14,  2,  0},
            { 5,  0, 18, 14}, {18, 14,  5,  0},
            { 8,  0, 15, 14}, {15, 14,  8,  0},
            {11,  0, 11, 14}, {11, 14, 11,  0},
            { 1,  3, 10, 11}, {10, 11,  1,  3},
            {12,  3, 21, 11}, {21, 11, 12,  3},
            { 4,  5, 17,  9}, {17,  9,  4,  5},
            { 7,  9, 14,  5}, {14,  5,  7,  9},
            { 2, 12,  8,  2}, { 8,  2,  2, 12},
            {14, 12, 20,  2}, {20,  2, 14, 12}
        };
        for (int a = 0; a < 24; a++) {
            map->starts[a] = cell_xy(pairs[a][0], pairs[a][1]);
            map->goals[a]  = cell_xy(pairs[a][2], pairs[a][3]);
        }
    } else {
        /* 26 AGVs with deterministic pseudo-random non-overlapping start/goal shuffle */
        map->num_agents = 26;
        uint8_t used_s[MAP_CELLS] = {0};
        uint8_t used_g[MAP_CELLS] = {0};
        uint64_t rng = 0x51A7F00D12345678ULL;
        for (int a = 0; a < 26; a++) {
            int s = 0, g = 0;
            do {
                s = (int)(glorp_splitmix64(&rng) % (uint64_t)MAP_CELLS);
            } while (map->blocked[s] || used_s[s]);
            used_s[s] = 1;
            do {
                g = (int)(glorp_splitmix64(&rng) % (uint64_t)MAP_CELLS);
            } while (map->blocked[g] || used_g[g] || g == s);
            used_g[g] = 1;
            map->starts[a] = s;
            map->goals[a] = g;
        }
    }

    /* Ensure starts & goals are unblocked */
    for (int a = 0; a < map->num_agents; a++) {
        map->blocked[map->starts[a]] = 0;
        map->blocked[map->goals[a]] = 0;
    }
    compute_goal_heuristics(map);
}
