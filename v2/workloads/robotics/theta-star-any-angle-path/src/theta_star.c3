module theta_star;

import los;
import mem;

const int MAX_PATH = 2048;
const double INF_COST = 1e18;

struct PlanResult {
    bool found;
    int waypoints;
    int expanded;
    double total_length;
}

struct PlannerWorkspace {
    double[los::MAX_CELLS] g_cost;
    double[los::MAX_CELLS] f_cost;
    int[los::MAX_CELLS] parent;
    int[los::MAX_CELLS] heap_nodes;
    int[los::MAX_CELLS] heap_pos;
    char[los::MAX_CELLS] closed;
    int heap_size;
    int[MAX_PATH] path_x;
    int[MAX_PATH] path_y;
    int path_len;
}

fn void heap_swap(PlannerWorkspace* ws, int i, int j) @inline {
    int ni = ws.heap_nodes[i];
    int nj = ws.heap_nodes[j];
    ws.heap_nodes[i] = nj;
    ws.heap_nodes[j] = ni;
    ws.heap_pos[nj] = i;
    ws.heap_pos[ni] = j;
}

fn void heap_sift_up(PlannerWorkspace* ws, int idx) {
    while (idx > 0) {
        int p = (idx - 1) >> 1;
        int n_idx = ws.heap_nodes[idx];
        int n_p = ws.heap_nodes[p];
        if (ws.f_cost[n_idx] < ws.f_cost[n_p] ||
            (ws.f_cost[n_idx] == ws.f_cost[n_p] && ws.g_cost[n_idx] > ws.g_cost[n_p])) {
            heap_swap(ws, idx, p);
            idx = p;
        } else {
            break;
        }
    }
}

fn void heap_sift_down(PlannerWorkspace* ws, int idx) {
    int n = ws.heap_size;
    while (true) {
        int left = idx * 2 + 1;
        if (left >= n) break;
        int best = left;
        int right = left + 1;
        if (right < n) {
            int nl = ws.heap_nodes[left];
            int nr = ws.heap_nodes[right];
            if (ws.f_cost[nr] < ws.f_cost[nl] ||
                (ws.f_cost[nr] == ws.f_cost[nl] && ws.g_cost[nr] > ws.g_cost[nl])) {
                best = right;
            }
        }
        int nb = ws.heap_nodes[best];
        int ni = ws.heap_nodes[idx];
        if (ws.f_cost[nb] < ws.f_cost[ni] ||
            (ws.f_cost[nb] == ws.f_cost[ni] && ws.g_cost[nb] > ws.g_cost[ni])) {
            heap_swap(ws, idx, best);
            idx = best;
        } else {
            break;
        }
    }
}

fn void heap_push_or_update(PlannerWorkspace* ws, int node) {
    int pos = ws.heap_pos[node];
    if (pos < 0) {
        pos = ws.heap_size;
        ws.heap_nodes[pos] = node;
        ws.heap_pos[node] = pos;
        ws.heap_size++;
    }
    heap_sift_up(ws, pos);
}

fn int heap_pop(PlannerWorkspace* ws) {
    int top = ws.heap_nodes[0];
    ws.heap_pos[top] = -1;
    ws.heap_size--;
    if (ws.heap_size > 0) {
        int last = ws.heap_nodes[ws.heap_size];
        ws.heap_nodes[0] = last;
        ws.heap_pos[last] = 0;
        heap_sift_down(ws, 0);
    }
    return top;
}

fn PlanResult plan_grid(los::GridMap* map, PlannerWorkspace* ws, int sx, int sy, int gx, int gy, bool use_theta) {
    PlanResult res;
    res.found = false;
    res.waypoints = 0;
    res.expanded = 0;
    res.total_length = 0.0;
    ws.path_len = 0;

    if (los::is_blocked(map, sx, sy) || los::is_blocked(map, gx, gy)) {
        return res;
    }

    int w = map.width;
    int h = map.height;
    int total = w * h;

    mem::memset(&ws.closed[0], 0, (usz)total);
    mem::memset(&ws.heap_pos[0], 0xFF, (usz)total * 4);
    mem::memset(&ws.parent[0], 0xFF, (usz)total * 4);
    for (int i = 0; i < total; i++) {
        ws.g_cost[i] = INF_COST;
        ws.f_cost[i] = INF_COST;
    }
    ws.heap_size = 0;

    int start_idx = sy * w + sx;
    int goal_idx = gy * w + gx;
    ws.g_cost[start_idx] = 0.0;
    ws.f_cost[start_idx] = los::dist_cells(sx, sy, gx, gy);
    ws.parent[start_idx] = start_idx;
    heap_push_or_update(ws, start_idx);

    const int[8] DX = { -1, 0, 1, -1, 1, -1, 0, 1 };
    const int[8] DY = { -1, -1, -1, 0, 0, 1, 1, 1 };

    while (ws.heap_size > 0) {
        int s = heap_pop(ws);
        if (s == goal_idx) {
            res.found = true;
            break;
        }
        if (ws.closed[s] != 0) continue;
        ws.closed[s] = 1;
        res.expanded++;

        int x = s % w;
        int y = s / w;
        int ps = ws.parent[s];
        int px = ps % w;
        int py = ps / w;

        for (int dir = 0; dir < 8; dir++) {
            int nx = x + DX[dir];
            int ny = y + DY[dir];
            if (los::is_blocked(map, nx, ny)) continue;
            // Disallow corner-cutting on diagonal neighbor steps
            if (DX[dir] != 0 && DY[dir] != 0) {
                if (los::is_blocked(map, x + DX[dir], y) || los::is_blocked(map, x, y + DY[dir])) {
                    continue;
                }
            }

            int nb = ny * w + nx;
            if (ws.closed[nb] != 0) continue;

            double cand_g;
            int cand_parent;

            if (use_theta && ps != s && los::line_of_sight(map, px, py, nx, ny)) {
                // Path 2: Any-angle shortcut directly from parent(s)
                cand_g = ws.g_cost[ps] + los::dist_cells(px, py, nx, ny);
                cand_parent = ps;
            } else {
                // Path 1: Standard grid-edge step from s
                cand_g = ws.g_cost[s] + los::dist_cells(x, y, nx, ny);
                cand_parent = s;
            }

            if (cand_g + 1e-11 < ws.g_cost[nb]) {
                ws.g_cost[nb] = cand_g;
                ws.parent[nb] = cand_parent;
                ws.f_cost[nb] = cand_g + los::dist_cells(nx, ny, gx, gy);
                heap_push_or_update(ws, nb);
            }
        }
    }

    if (!res.found) {
        return res;
    }

    // Reconstruct path backwards then reverse
    int count = 0;
    int cur = goal_idx;
    while (count < MAX_PATH) {
        ws.path_x[count] = cur % w;
        ws.path_y[count] = cur / w;
        count++;
        if (cur == start_idx) break;
        int p = ws.parent[cur];
        if (p < 0 || p == cur) break;
        cur = p;
    }
    for (int i = 0; i < count / 2; i++) {
        int j = count - 1 - i;
        int tx = ws.path_x[i];
        int ty = ws.path_y[i];
        ws.path_x[i] = ws.path_x[j];
        ws.path_y[i] = ws.path_y[j];
        ws.path_x[j] = tx;
        ws.path_y[j] = ty;
    }

    ws.path_len = count;
    res.waypoints = count;

    double len = 0.0;
    for (int i = 0; i + 1 < count; i++) {
        len += los::dist_cells(ws.path_x[i], ws.path_y[i], ws.path_x[i + 1], ws.path_y[i + 1]);
    }
    res.total_length = len;
    return res;
}

fn bool verify_path_los(los::GridMap* map, PlannerWorkspace* ws) {
    if (ws.path_len < 2) return ws.path_len == 1;
    for (int i = 0; i + 1 < ws.path_len; i++) {
        if (!los::line_of_sight(map, ws.path_x[i], ws.path_y[i], ws.path_x[i + 1], ws.path_y[i + 1])) {
            return false;
        }
    }
    return true;
}
