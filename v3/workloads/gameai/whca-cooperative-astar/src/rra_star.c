#include "whca.h"
#include "string.h"

#define RRA_INF 0x3FFFFFFF

static inline int32_t abs_i32(int32_t v) { return v < 0 ? -v : v; }

static inline int32_t cell_id(int16_t x, int16_t y) {
    return (int32_t)y * MAP_W + (int32_t)x;
}

static void heap_push(RraState *rra, int32_t f_score, uint16_t cell) {
    int32_t i = rra->heap_len++;
    while (i > 0) {
        int32_t p = (i - 1) >> 1;
        if (rra->heap[p].f_score <= f_score) break;
        rra->heap[i] = rra->heap[p];
        i = p;
    }
    rra->heap[i].f_score = f_score;
    rra->heap[i].cell = cell;
}

static RraHeapNode heap_pop(RraState *rra) {
    RraHeapNode top = rra->heap[0];
    RraHeapNode last = rra->heap[--rra->heap_len];
    int32_t i = 0;
    while (1) {
        int32_t l = (i << 1) + 1;
        if (l >= rra->heap_len) break;
        int32_t r = l + 1;
        int32_t best = (r < rra->heap_len && rra->heap[r].f_score < rra->heap[l].f_score) ? r : l;
        if (last.f_score <= rra->heap[best].f_score) break;
        rra->heap[i] = rra->heap[best];
        i = best;
    }
    rra->heap[i] = last;
    return top;
}

void rra_init(RraState *rra, int16_t gx, int16_t gy) {
    for (int32_t i = 0; i < MAP_CELLS; i++) {
        rra->g_rev[i] = RRA_INF;
    }
    memset(rra->closed, 0, sizeof(rra->closed));
    memset(rra->in_open, 0, sizeof(rra->in_open));
    rra->heap_len = 0;
    rra->goal_x = gx;
    rra->goal_y = gy;
    rra->expansions = 0;

    int32_t g_cell = cell_id(gx, gy);
    rra->g_rev[g_cell] = 0;
    rra->in_open[g_cell] = 1;
    heap_push(rra, 0, (uint16_t)g_cell);
}

/*
 * Reverse Resumable A*: returns exact obstacle-aware distance from (x, y) to goal.
 * If (x, y) is already closed, returns in O(1); otherwise resumes the backward A*
 * search from the saved priority queue until (x, y) is closed.
 */
int32_t rra_heuristic(const WhcaMap *map, RraState *rra, int16_t x, int16_t y) {
    if (x < 0 || x >= MAP_W || y < 0 || y >= MAP_H) return RRA_INF;
    int32_t target = cell_id(x, y);
    if (map->walls[target]) return RRA_INF;
    if (rra->closed[target]) return rra->g_rev[target];

    static const int16_t dx[4] = { 1, -1, 0, 0 };
    static const int16_t dy[4] = { 0, 0, 1, -1 };

    while (rra->heap_len > 0) {
        RraHeapNode cur = heap_pop(rra);
        int32_t cid = (int32_t)cur.cell;
        if (rra->closed[cid]) continue;
        rra->closed[cid] = 1;
        rra->expansions++;

        int16_t cx = (int16_t)(cid % MAP_W);
        int16_t cy = (int16_t)(cid / MAP_W);
        int32_t g_cur = rra->g_rev[cid];

        for (int d = 0; d < 4; d++) {
            int16_t nx = cx + dx[d];
            int16_t ny = cy + dy[d];
            if (nx < 0 || nx >= MAP_W || ny < 0 || ny >= MAP_H) continue;
            int32_t nid = cell_id(nx, ny);
            if (map->walls[nid] || rra->closed[nid]) continue;
            int32_t ng = g_cur + 1;
            if (ng < rra->g_rev[nid]) {
                rra->g_rev[nid] = ng;
                int32_t h = abs_i32((int32_t)nx - (int32_t)x) + abs_i32((int32_t)ny - (int32_t)y);
                heap_push(rra, ng + h, (uint16_t)nid);
            }
        }

        if (cid == target) {
            return rra->g_rev[target];
        }
    }

    return abs_i32((int32_t)x - (int32_t)rra->goal_x) + abs_i32((int32_t)y - (int32_t)rra->goal_y);
}
