#include "whca.h"
#include "glorp_shim.h"
#include "string.h"

WhcaContext *g_whca_ctx = NULL;

static StNode g_nodes[ST_ASTAR_CAP];
static int32_t g_open_heap[ST_ASTAR_CAP];

static void open_push(int32_t *heap_len, int32_t node_idx) {
    int32_t i = (*heap_len)++;
    int32_t f = g_nodes[node_idx].f;
    while (i > 0) {
        int32_t p = (i - 1) >> 1;
        if (g_nodes[g_open_heap[p]].f <= f) break;
        g_open_heap[i] = g_open_heap[p];
        i = p;
    }
    g_open_heap[i] = node_idx;
}

static int32_t open_pop(int32_t *heap_len) {
    int32_t top = g_open_heap[0];
    int32_t last = g_open_heap[--(*heap_len)];
    int32_t f_last = g_nodes[last].f;
    int32_t i = 0;
    while (1) {
        int32_t l = (i << 1) + 1;
        if (l >= *heap_len) break;
        int32_t r = l + 1;
        int32_t best = (r < *heap_len && g_nodes[g_open_heap[r]].f < g_nodes[g_open_heap[l]].f) ? r : l;
        if (f_last <= g_nodes[g_open_heap[best]].f) break;
        g_open_heap[i] = g_open_heap[best];
        i = best;
    }
    g_open_heap[i] = last;
    return top;
}

void whca_build_map(WhcaMap *map, int32_t scenario_id) {
    memset(map, 0, sizeof(*map));

    /* Outer border walls */
    for (int i = 0; i < MAP_W; i++) {
        map->walls[i] = 1;
        map->walls[(MAP_H - 1) * MAP_W + i] = 1;
        map->walls[i * MAP_W] = 1;
        map->walls[i * MAP_W + (MAP_W - 1)] = 1;
    }

    if ((scenario_id & 3) == 0) {
        /* Narrow 2-lane vertical corridor & central chambers */
        for (int y = 2; y < MAP_H - 2; y++) {
            if (y != 11 && y != 12 && y != 5 && y != 18) {
                map->walls[y * MAP_W + 11] = 1;
                map->walls[y * MAP_W + 12] = 1;
            }
        }
    } else if ((scenario_id & 3) == 1) {
        /* Warehouse shelving aisles */
        for (int bx = 5; bx <= 17; bx += 4) {
            for (int y = 4; y < 20; y++) {
                if (y != 11 && y != 12) {
                    map->walls[y * MAP_W + bx] = 1;
                }
            }
        }
    } else if ((scenario_id & 3) == 2) {
        /* 4-way roundabout hub */
        for (int y = 9; y <= 14; y++) {
            for (int x = 9; x <= 14; x++) {
                if (x >= 10 && x <= 13 && y >= 10 && y <= 13) {
                    map->walls[y * MAP_W + x] = 1;
                }
            }
        }
        for (int i = 3; i < 9; i++) {
            map->walls[i * MAP_W + 7] = 1;
            map->walls[(23 - i) * MAP_W + 16] = 1;
        }
    } else {
        /* Staggered pillars */
        for (int y = 4; y < 20; y += 4) {
            for (int x = 4; x < 20; x += 4) {
                map->walls[y * MAP_W + x] = 1;
                map->walls[y * MAP_W + x + 1] = 1;
            }
        }
    }

    /* Place NUM_AGENTS opposing/crossing start -> goal pairs on guaranteed open tiles */
    uint64_t rng = 0x5748434130303031ULL ^ ((uint64_t)(scenario_id + 1) * 0x9E3779B97F4A7C15ULL);
    uint8_t used_s[MAP_CELLS];
    uint8_t used_g[MAP_CELLS];
    memset(used_s, 0, sizeof(used_s));
    memset(used_g, 0, sizeof(used_g));

    for (int a = 0; a < NUM_AGENTS; a++) {
        int16_t sx, sy, gx, gy;
        while (1) {
            sx = (int16_t)(1 + (glorp_splitmix64(&rng) % (MAP_W - 2)));
            sy = (int16_t)(1 + (glorp_splitmix64(&rng) % (MAP_H - 2)));
            if ((a & 1) == 0 && sx > 10) sx = (int16_t)(1 + (sx % 9));
            if ((a & 1) == 1 && sx < 13) sx = (int16_t)(13 + (sx % 9));
            int cid = (int)sy * MAP_W + (int)sx;
            if (!map->walls[cid] && !used_s[cid]) {
                used_s[cid] = 1;
                break;
            }
        }
        while (1) {
            gx = (int16_t)(MAP_W - 1 - sx + (int16_t)((glorp_splitmix64(&rng) % 5) - 2));
            gy = (int16_t)(MAP_H - 1 - sy + (int16_t)((glorp_splitmix64(&rng) % 5) - 2));
            if (gx < 1) gx = 1;
            if (gx > MAP_W - 2) gx = MAP_W - 2;
            if (gy < 1) gy = 1;
            if (gy > MAP_H - 2) gy = MAP_H - 2;
            int cid = (int)gy * MAP_W + (int)gx;
            if (!map->walls[cid] && !used_g[cid]) {
                used_g[cid] = 1;
                break;
            }
        }
        map->start_x[a] = sx;
        map->start_y[a] = sy;
        map->goal_x[a] = gx;
        map->goal_y[a] = gy;
    }
}

int32_t whca_plan_agent_inner(int32_t agent, int32_t base_t) {
    WhcaContext *ctx = g_whca_ctx;
    const WhcaMap *map = ctx->map;
    RraState *rra = &ctx->rra[agent];

    int16_t sx = ctx->cur_x[agent];
    int16_t sy = ctx->cur_y[agent];
    int16_t gx = map->goal_x[agent];
    int16_t gy = map->goal_y[agent];

    /* 3D visited bitmap over local spacetime grid (MAP_CELLS * (WINDOW_W + 1)) */
    static uint8_t visited[MAP_CELLS * (WINDOW_W + 1)];
    memset(visited, 0, sizeof(visited));

    int32_t node_count = 0;
    int32_t heap_len = 0;

    int32_t h0 = rra_heuristic(map, rra, sx, sy);
    g_nodes[node_count] = (StNode){
        .x = sx, .y = sy, .t = 0, .parent_idx = -1, .g = 0, .f = h0 * 2
    };
    visited[(size_t)sy * MAP_W + (size_t)sx] = 1;
    open_push(&heap_len, node_count++);

    static const int16_t dx[4] = { 1, -1, 0, 0 };
    static const int16_t dy[4] = { 0, 0, 1, -1 };

    int32_t best_leaf = -1;
    int32_t best_leaf_f = 0x3FFFFFFF;

    while (heap_len > 0) {
        int32_t cur_idx = open_pop(&heap_len);
        StNode cur = g_nodes[cur_idx];

        if (cur.t == WINDOW_W) {
            best_leaf = cur_idx;
            break;
        }
        if (cur.t > 0 && cur.x == gx && cur.y == gy && cur.f < best_leaf_f) {
            best_leaf = cur_idx;
            best_leaf_f = cur.f;
        }

        int16_t nt = (int16_t)(cur.t + 1);
        int16_t abs_t_cur = (int16_t)(base_t + cur.t);
        int16_t abs_t_next = (int16_t)(base_t + nt);

        /* Prepare 4 cardinal neighbor evaluations for relaxed SIMD batching */
        int32_t h_vals[4];
        int32_t blk_vals[4];
        int32_t f_vals[4];
        for (int d = 0; d < 4; d++) {
            int16_t nx = cur.x + dx[d];
            int16_t ny = cur.y + dy[d];
            if (nx < 0 || nx >= MAP_W || ny < 0 || ny >= MAP_H || map->walls[(int)ny * MAP_W + nx]) {
                blk_vals[d] = 1;
                h_vals[d] = 0x1FFFFFFF;
            } else if (visited[((size_t)nt * MAP_CELLS) + (size_t)ny * MAP_W + (size_t)nx]) {
                blk_vals[d] = 1;
                h_vals[d] = 0x1FFFFFFF;
            } else if (st_is_vertex_reserved(&ctx->st, nx, ny, abs_t_next, (int16_t)agent) ||
                       st_is_edge_reserved(&ctx->st, cur.x, cur.y, nx, ny, abs_t_cur, (int16_t)agent)) {
                blk_vals[d] = 1;
                h_vals[d] = 0x1FFFFFFF;
            } else {
                blk_vals[d] = 0;
                h_vals[d] = rra_heuristic(map, rra, nx, ny);
            }
        }

        /* Scale g/h by 2 so staying at goal costs 0, moving costs 2, waiting costs 2 */
        int32_t h_scaled[4] = { h_vals[0] * 2, h_vals[1] * 2, h_vals[2] * 2, h_vals[3] * 2 };
        st_eval_4dirs_simd(h_scaled, blk_vals, cur.g + 1, f_vals);
        ctx->simd_evals++;

        for (int d = 0; d < 4; d++) {
            if (blk_vals[d] != 0 || node_count >= ST_ASTAR_CAP) continue;
            int16_t nx = cur.x + dx[d];
            int16_t ny = cur.y + dy[d];
            visited[((size_t)nt * MAP_CELLS) + (size_t)ny * MAP_W + (size_t)nx] = 1;
            int32_t step_cost = (cur.x == gx && cur.y == gy && nx == gx && ny == gy) ? 0 : 2;
            g_nodes[node_count] = (StNode){
                .x = nx, .y = ny, .t = nt, .parent_idx = (int16_t)cur_idx,
                .g = cur.g + step_cost, .f = cur.g + step_cost + h_scaled[d]
            };
            open_push(&heap_len, node_count++);
        }

        /* Wait action at (cur.x, cur.y, nt) */
        if (node_count < ST_ASTAR_CAP &&
            !visited[((size_t)nt * MAP_CELLS) + (size_t)cur.y * MAP_W + (size_t)cur.x] &&
            !st_is_vertex_reserved(&ctx->st, cur.x, cur.y, abs_t_next, (int16_t)agent)) {
            visited[((size_t)nt * MAP_CELLS) + (size_t)cur.y * MAP_W + (size_t)cur.x] = 1;
            int32_t hw = rra_heuristic(map, rra, cur.x, cur.y) * 2;
            int32_t wait_cost = (cur.x == gx && cur.y == gy) ? 0 : 2;
            g_nodes[node_count] = (StNode){
                .x = cur.x, .y = cur.y, .t = nt, .parent_idx = (int16_t)cur_idx,
                .g = cur.g + wait_cost, .f = cur.g + wait_cost + hw
            };
            open_push(&heap_len, node_count++);
        }
    }

    if (best_leaf < 0) {
        whca_throw_blocked(agent, base_t);
    }

    /* Reconstruct window trajectory back to t=0 */
    int32_t trace = best_leaf;
    int16_t last_t = g_nodes[trace].t;
    for (int t = last_t + 1; t <= WINDOW_W; t++) {
        ctx->plan_x[agent][t] = g_nodes[trace].x;
        ctx->plan_y[agent][t] = g_nodes[trace].y;
    }
    while (trace >= 0) {
        StNode n = g_nodes[trace];
        ctx->plan_x[agent][n.t] = n.x;
        ctx->plan_y[agent][n.t] = n.y;
        trace = n.parent_idx;
    }

    for (int t = 0; t < WINDOW_W; t++) {
        int16_t x0 = ctx->plan_x[agent][t];
        int16_t y0 = ctx->plan_y[agent][t];
        int16_t x1 = ctx->plan_x[agent][t + 1];
        int16_t y1 = ctx->plan_y[agent][t + 1];
        st_reserve_vertex(&ctx->st, x1, y1, (int16_t)(base_t + t + 1), (int16_t)agent);
        if (x0 != x1 || y0 != y1) {
            st_reserve_edge(&ctx->st, x0, y0, x1, y1, (int16_t)(base_t + t), (int16_t)agent);
        }
    }
    return 0;
}

void whca_run_scenario(WhcaContext *ctx, const WhcaMap *map, uint32_t *out_reached, uint32_t *out_collisions) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->map = map;
    ctx->st.current_gen = 1;
    g_whca_ctx = ctx;

    for (int a = 0; a < NUM_AGENTS; a++) {
        ctx->cur_x[a] = map->start_x[a];
        ctx->cur_y[a] = map->start_y[a];
        rra_init(&ctx->rra[a], map->goal_x[a], map->goal_y[a]);
    }

    uint32_t collisions = 0;
    int32_t replan_period = WINDOW_W / 2;

    for (int32_t tick = 0; tick < MAX_TICKS; tick += replan_period) {
        st_reset(&ctx->st);

        /* Rotate agent priority order each window to prevent livelock/starvation */
        int32_t prio_offset = (tick / replan_period) % NUM_AGENTS;
        for (int k = 0; k < NUM_AGENTS; k++) {
            int32_t a = (k + prio_offset) % NUM_AGENTS;
            st_reserve_vertex(&ctx->st, ctx->cur_x[a], ctx->cur_y[a], (int16_t)tick, (int16_t)a);
            int32_t rc = whca_try_plan_agent(a, tick);
            if (rc < 0) {
                ctx->blocked_events++;
                for (int t = 0; t <= WINDOW_W; t++) {
                    ctx->plan_x[a][t] = ctx->cur_x[a];
                    ctx->plan_y[a][t] = ctx->cur_y[a];
                    st_reserve_vertex(&ctx->st, ctx->cur_x[a], ctx->cur_y[a], (int16_t)(tick + t), (int16_t)a);
                }
            }
        }

        /* Execute `replan_period` steps and verify collision freedom */
        for (int step = 0; step < replan_period; step++) {
            int16_t prev_x[NUM_AGENTS], prev_y[NUM_AGENTS];
            for (int a = 0; a < NUM_AGENTS; a++) {
                prev_x[a] = ctx->cur_x[a];
                prev_y[a] = ctx->cur_y[a];
                int16_t nx = ctx->plan_x[a][step + 1];
                int16_t ny = ctx->plan_y[a][step + 1];
                if (nx != prev_x[a] || ny != prev_y[a]) {
                    ctx->total_steps++;
                }
                ctx->cur_x[a] = nx;
                ctx->cur_y[a] = ny;
                if (nx == map->goal_x[a] && ny == map->goal_y[a]) {
                    ctx->reached[a] = 1;
                }
            }

            for (int i = 0; i < NUM_AGENTS; i++) {
                for (int j = i + 1; j < NUM_AGENTS; j++) {
                    if (ctx->cur_x[i] == ctx->cur_x[j] && ctx->cur_y[i] == ctx->cur_y[j]) {
                        collisions++;
                    }
                    if (ctx->cur_x[i] == prev_x[j] && ctx->cur_y[i] == prev_y[j] &&
                        ctx->cur_x[j] == prev_x[i] && ctx->cur_y[j] == prev_y[i]) {
                        collisions++;
                    }
                }
            }
        }
    }

    uint32_t reached = 0;
    for (int a = 0; a < NUM_AGENTS; a++) {
        if (ctx->cur_x[a] == map->goal_x[a] && ctx->cur_y[a] == map->goal_y[a]) {
            reached++;
        }
    }
    *out_reached = reached;
    *out_collisions = collisions;
}
