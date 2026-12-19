#include "frontier.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* WFD mark flags */
#define MAP_OPEN   0x01
#define MAP_CLOSED 0x02
#define F_OPEN     0x04
#define F_CLOSED   0x08

static int is_frontier_cell(const ExplorationMap *em, int cell) {
    if (em->state[cell] != CELL_FREE) return 0;
    int x = cell % GRID_W;
    int y = cell / GRID_W;
    const int dx[4] = {1, -1, 0, 0};
    const int dy[4] = {0, 0, 1, -1};
    for (int d = 0; d < 4; d++) {
        int nx = x + dx[d], ny = y + dy[d];
        if (nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H) continue;
        if (em->state[ny * GRID_W + nx] == CELL_UNKNOWN) return 1;
    }
    return 0;
}

/* Shortest path BFS over KNOWN FREE cells from start to target, returns next cell up to max_stride away */
static int plan_step_toward(const ExplorationMap *em, int start_cell, int target_cell, int max_stride) {
    int32_t parent[GRID_CELLS];
    int32_t q[GRID_CELLS];
    for (int i = 0; i < GRID_CELLS; i++) parent[i] = -1;

    int head = 0, tail = 0;
    parent[start_cell] = start_cell;
    q[tail++] = start_cell;

    const int dx[4] = {1, -1, 0, 0};
    const int dy[4] = {0, 0, 1, -1};
    int found = 0;

    while (head < tail) {
        int cur = q[head++];
        if (cur == target_cell) {
            found = 1;
            break;
        }
        int cx = cur % GRID_W, cy = cur / GRID_W;
        for (int d = 0; d < 4; d++) {
            int nx = cx + dx[d], ny = cy + dy[d];
            if (nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H) continue;
            int nc = ny * GRID_W + nx;
            if (parent[nc] != -1) continue;
            if (em->state[nc] != CELL_FREE) continue;
            parent[nc] = cur;
            q[tail++] = nc;
        }
    }

    if (!found) return start_cell;

    int path[GRID_CELLS];
    int plen = 0;
    int cur = target_cell;
    while (cur != start_cell && plen < GRID_CELLS) {
        path[plen++] = cur;
        cur = parent[cur];
    }
    if (plen == 0) return start_cell;
    int take = plen < max_stride ? plen : max_stride;
    return path[plen - take];
}

uint64_t run_frontier_exploration(int map_id) {
    ExplorationMap *em = (ExplorationMap *)glorp_calloc(1, sizeof(ExplorationMap));
    build_floorplan(map_id, em);

    gc_frontier_reset(GRID_CELLS + 64);

    int rx = em->start_x;
    int ry = em->start_y;
    uint8_t marks[GRID_CELLS];
    int32_t dist_map[GRID_CELLS];

    uint64_t path_hash = glorp_fnv1a64_init();
    int cluster_seq = 0;

    const int dx8[8] = {1, -1, 0, 0, 1, 1, -1, -1};
    const int dy8[8] = {0, 0, 1, -1, 1, -1, 1, -1};
    const int dx4[4] = {1, -1, 0, 0};
    const int dy4[4] = {0, 0, 1, -1};

    for (int step = 0; step < 26; step++) {
        raycast_lidar_scan(em, rx, ry);

        gc_step_clear_clusters();
        for (int i = 0; i < GRID_CELLS; i++) {
            marks[i] = 0;
            dist_map[i] = 0;
        }

        int start_cell = ry * GRID_W + rx;
        marks[start_cell] |= MAP_OPEN;
        gc_mapq_push(start_cell, 0);

        /* Wavefront Frontier Detection (WFD) */
        while (!gc_mapq_empty()) {
            int p_dist = 0;
            int p = gc_mapq_pop(&p_dist);
            if (p < 0) break;
            if (marks[p] & MAP_CLOSED) continue;
            dist_map[p] = p_dist;

            if (is_frontier_cell(em, p) && !(marks[p] & (F_OPEN | F_CLOSED))) {
                /* Inner BFS to extract connected frontier cluster */
                int c_cells[512];
                int c_len = 0;
                int c_sum_x = 0, c_sum_y = 0, c_sum_dist = 0, c_gain = 0;

                marks[p] |= F_OPEN;
                gc_fq_push(p);

                while (!gc_fq_empty()) {
                    int q = gc_fq_pop();
                    if (q < 0) break;
                    if (marks[q] & (MAP_CLOSED | F_CLOSED)) continue;

                    if (is_frontier_cell(em, q)) {
                        int qx = q % GRID_W, qy = q / GRID_W;
                        if (c_len < 512) c_cells[c_len++] = q;
                        c_sum_x += qx;
                        c_sum_y += qy;
                        c_sum_dist += (dist_map[q] > 0 ? dist_map[q] : p_dist);
                        c_gain += estimate_info_gain(em, qx, qy);

                        for (int d = 0; d < 8; d++) {
                            int nx = qx + dx8[d], ny = qy + dy8[d];
                            if (nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H) continue;
                            int w = ny * GRID_W + nx;
                            if (!(marks[w] & (F_OPEN | F_CLOSED | MAP_CLOSED))) {
                                marks[w] |= F_OPEN;
                                gc_fq_push(w);
                            }
                        }
                    }
                    marks[q] |= F_CLOSED;
                }

                if (c_len > 0) {
                    /* Pick frontier cell closest to cluster centroid */
                    int cx = c_sum_x / c_len;
                    int cy = c_sum_y / c_len;
                    int rep = c_cells[0];
                    int best_d2 = 0x7FFFFFFF;
                    for (int k = 0; k < c_len; k++) {
                        int fx = c_cells[k] % GRID_W, fy = c_cells[k] / GRID_W;
                        int d2 = (fx - cx) * (fx - cx) + (fy - cy) * (fy - cy);
                        if (d2 < best_d2) {
                            best_d2 = d2;
                            rep = c_cells[k];
                        }
                    }
                    gc_cluster_add(cluster_seq++, c_len, c_sum_dist, c_gain, rep);
                }

                for (int k = 0; k < c_len; k++) {
                    marks[c_cells[k]] |= MAP_CLOSED;
                }
            }

            int px = p % GRID_W, py = p / GRID_W;
            for (int d = 0; d < 4; d++) {
                int nx = px + dx4[d], ny = py + dy4[d];
                if (nx < 0 || nx >= GRID_W || ny < 0 || ny >= GRID_H) continue;
                int v = ny * GRID_W + nx;
                if (em->state[v] != CELL_FREE) continue;
                if (!(marks[v] & (MAP_OPEN | MAP_CLOSED))) {
                    marks[v] |= MAP_OPEN;
                    dist_map[v] = p_dist + 1;
                    gc_mapq_push(v, p_dist + 1);
                }
            }
            marks[p] |= MAP_CLOSED;
        }

        int goal_cell = gc_cluster_select_best();
        if (goal_cell < 0) break;

        int next_cell = plan_step_toward(em, start_cell, goal_cell, 5);
        rx = next_cell % GRID_W;
        ry = next_cell / GRID_W;

        path_hash = glorp_fnv1a64_u64(path_hash, (uint64_t)((rx << 16) | ry));
    }

    int explored_free = 0, explored_occ = 0;
    for (int i = 0; i < GRID_CELLS; i++) {
        if (em->state[i] == CELL_FREE) explored_free++;
        else if (em->state[i] == CELL_OCCUPIED) explored_occ++;
    }

    uint64_t map_h = XXH64(em->state, GRID_CELLS, 0xF20701ULL ^ (uint64_t)map_id);
    uint64_t gc_h = gc_frontier_digest();
    uint64_t out_h = glorp_fnv1a64_u64(map_h, path_hash);
    out_h = glorp_fnv1a64_u64(out_h, gc_h);
    out_h = glorp_fnv1a64_u64(out_h, (uint64_t)((explored_free << 16) | explored_occ));

    glorp_free(em);
    return out_h;
}
