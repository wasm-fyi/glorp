#include "sokoban.hpp"

namespace soko {

namespace {

struct RevNode {
    StateKey state;
    uint8_t actual_player;
    uint16_t pull_depth;
    uint16_t box_switches;
    int8_t last_box;
};

bool is_interior_room_cell(const Board& b, int x, int y) {
    return x > 0 && x < b.w - 1 && y > 0 && y < b.h - 1 && b.is_floor(b.idx(x, y));
}

int count_floor_neighbors(const Board& b, int x, int y) {
    int c = 0;
    for (int d = 0; d < 4; d++) {
        int nx = x + DX[d];
        int ny = y + DY[d];
        if (b.in_bounds(nx, ny) && b.is_floor(b.idx(nx, ny))) c++;
    }
    return c;
}

Board build_procedural_room(int w, int h, int num_boxes, uint64_t& rng) {
    Board b;
    b.w = w;
    b.h = h;
    b.num_boxes = num_boxes;

    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
            bool border = (x == 0 || y == 0 || x == w - 1 || y == h - 1);
            b.cells[b.idx(x, y)] = border ? WALL : FLOOR;
        }
    }

    // Carve interior pillars / alcoves while preserving full floor connectivity
    int target_walls = ((w - 2) * (h - 2)) / 5;
    for (int attempt = 0; attempt < target_walls * 4 && target_walls > 0; attempt++) {
        int x = 1 + static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(w - 2));
        int y = 1 + static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(h - 2));
        int p = b.idx(x, y);
        if (b.cells[p] != FLOOR) continue;

        b.cells[p] = WALL;

        // Verify single connected floor component and avoid dead-end 1-tile pockets
        int total_floor = 0;
        int first_floor = -1;
        bool dead_ok = true;
        for (int yy = 1; yy < h - 1; yy++) {
            for (int xx = 1; xx < w - 1; xx++) {
                int idx = b.idx(xx, yy);
                if (b.cells[idx] == FLOOR) {
                    total_floor++;
                    if (first_floor < 0) first_floor = idx;
                    if (count_floor_neighbors(b, xx, yy) < 1) dead_ok = false;
                }
            }
        }

        if (!dead_ok || first_floor < 0) {
            b.cells[p] = FLOOR;
            continue;
        }

        uint8_t seen[MAX_CELLS]{};
        uint8_t q[MAX_CELLS];
        int head = 0, tail = 0;
        q[tail++] = static_cast<uint8_t>(first_floor);
        seen[first_floor] = 1;
        while (head < tail) {
            int cur = q[head++];
            int cx = cur % w;
            int cy = cur / w;
            for (int d = 0; d < 4; d++) {
                int nx = cx + DX[d];
                int ny = cy + DY[d];
                int ni = b.idx(nx, ny);
                if (b.is_floor(ni) && !seen[ni]) {
                    seen[ni] = 1;
                    q[tail++] = static_cast<uint8_t>(ni);
                }
            }
        }

        if (tail != total_floor) {
            b.cells[p] = FLOOR;
        } else {
            target_walls--;
        }
    }

    // Place goals on well-connected interior squares (prefer >= 2 neighbors so boxes can be pulled out)
    uint8_t candidates[MAX_CELLS];
    int n_cand = 0;
    for (int y = 1; y < h - 1; y++) {
        for (int x = 1; x < w - 1; x++) {
            if (is_interior_room_cell(b, x, y) && count_floor_neighbors(b, x, y) >= 2) {
                candidates[n_cand++] = static_cast<uint8_t>(b.idx(x, y));
            }
        }
    }
    if (n_cand < num_boxes) {
        n_cand = 0;
        for (int y = 1; y < h - 1; y++) {
            for (int x = 1; x < w - 1; x++) {
                if (is_interior_room_cell(b, x, y)) {
                    candidates[n_cand++] = static_cast<uint8_t>(b.idx(x, y));
                }
            }
        }
    }

    // Deterministic Fisher-Yates shuffle
    for (int i = n_cand - 1; i > 0; i--) {
        int j = static_cast<int>(glorp_splitmix64(&rng) % static_cast<uint64_t>(i + 1));
        uint8_t tmp = candidates[i];
        candidates[i] = candidates[j];
        candidates[j] = tmp;
    }

    for (int i = 0; i < num_boxes; i++) {
        uint8_t gp = candidates[i];
        b.cells[gp] = GOAL;
        b.goals[i] = gp;
    }
    sort_boxes(b.goals, num_boxes);

    return b;
}

} // namespace

GeneratedPuzzle generate_puzzle(int w, int h, int num_boxes, uint64_t seed, uint32_t max_rev_states) {
    uint64_t rng = seed;
    Board best_board;
    StateKey best_state;
    int32_t best_score = -1000000;
    uint16_t best_depth = 0;
    uint16_t best_switches = 0;
    uint16_t best_off_goals = 0;
    uint32_t total_explored = 0;

    // Try a few candidate room/goal layouts and pick the deepest reverse-play puzzle
    for (int layout_try = 0; layout_try < 3; layout_try++) {
        Board b = build_procedural_room(w, h, num_boxes, rng);

        RevNode* queue = static_cast<RevNode*>(glorp_malloc(sizeof(RevNode) * max_rev_states));
        StateHashSet visited(16384);
        uint32_t q_head = 0;
        uint32_t q_tail = 0;

        // Seed reverse BFS from all distinct player-reachable components around the solved goal state
        uint8_t init_boxes[MAX_BOXES]{};
        for (int i = 0; i < num_boxes; i++) init_boxes[i] = b.goals[i];

        bool box_occ[MAX_CELLS]{};
        for (int i = 0; i < num_boxes; i++) box_occ[init_boxes[i]] = true;

        uint8_t reach[MAX_CELLS]{};
        for (int i = 0; i < num_boxes; i++) {
            int bx = init_boxes[i] % b.w;
            int by = init_boxes[i] / b.w;
            for (int d = 0; d < 4; d++) {
                int px = bx + DX[d];
                int py = by + DY[d];
                int p2x = px + DX[d];
                int p2y = py + DY[d];
                if (!b.in_bounds(px, py) || !b.in_bounds(p2x, p2y)) continue;
                uint8_t p1 = static_cast<uint8_t>(b.idx(px, py));
                uint8_t p2 = static_cast<uint8_t>(b.idx(p2x, p2y));
                if (!b.is_floor(p1) || !b.is_floor(p2) || box_occ[p1] || box_occ[p2]) continue;

                StateKey sk;
                sk.num_boxes = static_cast<uint8_t>(num_boxes);
                for (int k = 0; k < num_boxes; k++) sk.boxes[k] = init_boxes[k];
                sk.player_norm = compute_reachable(b, sk.boxes, num_boxes, p1, reach);
                if (visited.insert(sk) && q_tail < max_rev_states) {
                    queue[q_tail++] = RevNode{sk, p1, 0, 0, -1};
                }
            }
        }

        while (q_head < q_tail) {
            RevNode cur = queue[q_head++];
            total_explored++;

            int off_goals = 0;
            bool cur_occ[MAX_CELLS]{};
            for (int i = 0; i < num_boxes; i++) {
                cur_occ[cur.state.boxes[i]] = true;
                if (!b.is_goal(cur.state.boxes[i])) off_goals++;
            }

            // Score candidate state: favor deep pulls, box switches, and all boxes pulled off goals
            int32_t score = static_cast<int32_t>(cur.pull_depth) * 5
                          + static_cast<int32_t>(cur.box_switches) * 3
                          + off_goals * 16
                          - (num_boxes - off_goals) * 12;

            if (cur.pull_depth >= 4 && off_goals >= num_boxes - 1 && score > best_score) {
                best_score = score;
                best_board = b;
                best_state = cur.state;
                best_state.player_norm = cur.actual_player;
                best_depth = cur.pull_depth;
                best_switches = cur.box_switches;
                best_off_goals = static_cast<uint16_t>(off_goals);
            }

            if (q_tail >= max_rev_states) continue;

            compute_reachable(b, cur.state.boxes, num_boxes, cur.actual_player, reach);

            // Reverse pull transitions: for each box i and direction d
            for (int i = 0; i < num_boxes; i++) {
                uint8_t bpos = cur.state.boxes[i];
                int bx = bpos % b.w;
                int by = bpos / b.w;
                for (int d = 0; d < 4; d++) {
                    int px = bx + DX[d];
                    int py = by + DY[d];
                    int p2x = px + DX[d];
                    int p2y = py + DY[d];
                    if (!b.in_bounds(px, py) || !b.in_bounds(p2x, p2y)) continue;
                    uint8_t pull_from_player = static_cast<uint8_t>(b.idx(px, py));
                    uint8_t player_dest = static_cast<uint8_t>(b.idx(p2x, p2y));

                    if (!reach[pull_from_player]) continue;
                    if (!b.is_floor(player_dest) || cur_occ[player_dest]) continue;

                    StateKey next_k = cur.state;
                    next_k.boxes[i] = pull_from_player;
                    sort_boxes(next_k.boxes, num_boxes);

                    uint8_t reach2[MAX_CELLS];
                    next_k.player_norm = compute_reachable(b, next_k.boxes, num_boxes, player_dest, reach2);

                    if (visited.insert(next_k)) {
                        uint16_t sw = cur.box_switches + ((cur.last_box >= 0 && cur.last_box != i) ? 1 : 0);
                        queue[q_tail++] = RevNode{
                            next_k,
                            player_dest,
                            static_cast<uint16_t>(cur.pull_depth + 1),
                            sw,
                            static_cast<int8_t>(i)
                        };
                        if (q_tail >= max_rev_states) break;
                    }
                }
                if (q_tail >= max_rev_states) break;
            }
        }
    }

    GeneratedPuzzle out;
    out.board = best_board;
    out.start_state = best_state;
    out.pull_depth = best_depth;
    out.box_switches = best_switches;
    out.boxes_off_goals = best_off_goals;
    out.reverse_explored = total_explored;
    out.difficulty_score = best_score;
    return out;
}

} // namespace soko
