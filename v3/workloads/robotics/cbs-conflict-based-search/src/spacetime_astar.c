#include "cbs.h"
#include "glorp_shim.h"

#define ST_STATES (MAP_CELLS * MAX_TIME)

typedef struct {
    int32_t state;
    uint16_t f;
    uint16_t cats;
    uint16_t g;
} HeapItem;

static inline int item_less(const HeapItem *a, const HeapItem *b) {
    if (a->f != b->f) return a->f < b->f;
    if (a->cats != b->cats) return a->cats < b->cats;
    return a->g > b->g; /* prefer higher g on ties (closer to goal) */
}

static void heap_push(HeapItem *heap, int *len, HeapItem val) {
    int i = (*len)++;
    heap[i] = val;
    while (i > 0) {
        int p = (i - 1) >> 1;
        if (!item_less(&heap[i], &heap[p])) break;
        HeapItem tmp = heap[p];
        heap[p] = heap[i];
        heap[i] = tmp;
        i = p;
    }
}

static HeapItem heap_pop(HeapItem *heap, int *len) {
    HeapItem top = heap[0];
    int n = --(*len);
    if (n > 0) {
        heap[0] = heap[n];
        int i = 0;
        while (1) {
            int l = (i << 1) + 1;
            if (l >= n) break;
            int best = i;
            if (item_less(&heap[l], &heap[best])) best = l;
            int r = l + 1;
            if (r < n && item_less(&heap[r], &heap[best])) best = r;
            if (best == i) break;
            HeapItem tmp = heap[best];
            heap[best] = heap[i];
            heap[i] = tmp;
            i = best;
        }
    }
    return top;
}

static int is_constrained(
    const CbsConstraint *cons,
    int ncons,
    int u,
    int v,
    int next_t
) {
    for (int i = 0; i < ncons; i++) {
        if (cons[i].t != next_t) continue;
        if (cons[i].kind == 0) {
            if (cons[i].v == v) return 1;
        } else {
            if (cons[i].u == u && cons[i].v == v) return 1;
        }
    }
    return 0;
}

static int count_cat_conflicts(
    const AgentPath *all_paths,
    int num_agents,
    int self_agent,
    int u,
    int v,
    int next_t
) {
    if (!all_paths) return 0;
    int cnt = 0;
    for (int a = 0; a < num_agents; a++) {
        if (a == self_agent || all_paths[a].len <= 0) continue;
        int len = all_paths[a].len;
        int cur_c = (next_t < len) ? all_paths[a].cells[next_t] : all_paths[a].cells[len - 1];
        if (cur_c == v) cnt++;
        int prev_t = next_t - 1;
        int prev_c = (prev_t < len) ? all_paths[a].cells[prev_t] : all_paths[a].cells[len - 1];
        if (prev_c == v && cur_c == u && u != v) cnt++;
    }
    return cnt;
}

int spacetime_astar_plan(
    const WarehouseMap *map,
    int agent_id,
    const CbsConstraint *constraints,
    int num_constraints,
    const AgentPath *all_paths,
    int num_agents,
    AgentPath *out_path
) {
    int start = map->starts[agent_id];
    int goal = map->goals[agent_id];

    int max_goal_constraint_t = 0;
    for (int i = 0; i < num_constraints; i++) {
        if (constraints[i].kind == 0 && constraints[i].v == goal && constraints[i].t > max_goal_constraint_t) {
            max_goal_constraint_t = constraints[i].t;
        }
    }

    uint16_t *g_cost = (uint16_t *)glorp_malloc(ST_STATES * sizeof(uint16_t));
    uint16_t *cat_best = (uint16_t *)glorp_malloc(ST_STATES * sizeof(uint16_t));
    int32_t *parent = (int32_t *)glorp_malloc(ST_STATES * sizeof(int32_t));
    uint8_t *closed = (uint8_t *)glorp_malloc(ST_STATES * sizeof(uint8_t));
    HeapItem *heap = (HeapItem *)glorp_malloc(ST_STATES * sizeof(HeapItem));

    for (int i = 0; i < ST_STATES; i++) {
        g_cost[i] = 0xFFFFu;
        cat_best[i] = 0xFFFFu;
        parent[i] = -1;
        closed[i] = 0;
    }

    int heap_len = 0;
    int s0 = start; /* t=0 -> 0 * MAP_CELLS + start */
    g_cost[s0] = 0;
    cat_best[s0] = 0;
    uint16_t h0 = map->h_dist[agent_id][start];
    heap_push(heap, &heap_len, (HeapItem){s0, h0, 0, 0});

    const int dx[5] = {0, 1, -1, 0, 0};
    const int dy[5] = {0, 0, 0, 1, -1};
    int goal_state = -1;

    while (heap_len > 0) {
        HeapItem cur = heap_pop(heap, &heap_len);
        int st = cur.state;
        if (closed[st]) continue;
        closed[st] = 1;

        int t = st / MAP_CELLS;
        int cell = st % MAP_CELLS;

        if (cell == goal && t >= max_goal_constraint_t) {
            goal_state = st;
            break;
        }
        if (t + 1 >= MAX_TIME) continue;

        int cx = cell % MAP_W;
        int cy = cell / MAP_W;
        int nt = t + 1;

        for (int d = 0; d < 5; d++) {
            int nx = cx + dx[d];
            int ny = cy + dy[d];
            if (nx < 0 || nx >= MAP_W || ny < 0 || ny >= MAP_H) continue;
            int nc = ny * MAP_W + nx;
            if (map->blocked[nc]) continue;
            if (is_constrained(constraints, num_constraints, cell, nc, nt)) continue;

            int nst = nt * MAP_CELLS + nc;
            if (closed[nst]) continue;

            uint16_t ng = (uint16_t)(cur.g + 1);
            uint16_t ncat = (uint16_t)(cur.cats + count_cat_conflicts(all_paths, num_agents, agent_id, cell, nc, nt));
            if (ng < g_cost[nst] || (ng == g_cost[nst] && ncat < cat_best[nst])) {
                g_cost[nst] = ng;
                cat_best[nst] = ncat;
                parent[nst] = st;
                uint16_t h = map->h_dist[agent_id][nc];
                if (h == 0xFFFFu) continue;
                heap_push(heap, &heap_len, (HeapItem){nst, (uint16_t)(ng + h), ncat, ng});
            }
        }
    }

    int ok = 0;
    if (goal_state >= 0) {
        int len = (goal_state / MAP_CELLS) + 1;
        out_path->len = len;
        int s = goal_state;
        for (int i = len - 1; i >= 0; i--) {
            out_path->cells[i] = (uint16_t)(s % MAP_CELLS);
            s = parent[s];
        }
        ok = 1;
    }

    glorp_free(heap);
    glorp_free(closed);
    glorp_free(parent);
    glorp_free(cat_best);
    glorp_free(g_cost);
    return ok;
}
