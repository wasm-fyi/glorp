#include "sokoban.hpp"

namespace soko {

namespace {

struct FwdNode {
    StateKey state;
    uint8_t actual_player;
    uint16_t pushes;
};

// Static deadlock detection: a square is dead if a box placed there can NEVER be pushed to any goal.
// Computed by backward push reachability from every goal on an empty board.
void compute_dead_squares(const Board& b, uint8_t* dead_out) {
    for (int i = 0; i < b.w * b.h; i++) dead_out[i] = 1;

    uint8_t q[MAX_CELLS];
    int head = 0, tail = 0;
    for (int g = 0; g < b.num_boxes; g++) {
        uint8_t gp = b.goals[g];
        if (dead_out[gp]) {
            dead_out[gp] = 0;
            q[tail++] = gp;
        }
    }

    while (head < tail) {
        uint8_t cur = q[head++];
        int bx = cur % b.w;
        int by = cur / b.w;
        for (int d = 0; d < 4; d++) {
            // If box was pushed from (bx+dx, by+dy) to (bx, by), player stood at (bx+2*dx, by+2*dy)
            int prev_x = bx + DX[d];
            int prev_y = by + DY[d];
            int pl_x = prev_x + DX[d];
            int pl_y = prev_y + DY[d];
            if (!b.in_bounds(prev_x, prev_y) || !b.in_bounds(pl_x, pl_y)) continue;
            uint8_t prev_p = static_cast<uint8_t>(b.idx(prev_x, prev_y));
            uint8_t pl_p = static_cast<uint8_t>(b.idx(pl_x, pl_y));
            if (b.is_floor(prev_p) && b.is_floor(pl_p) && dead_out[prev_p]) {
                dead_out[prev_p] = 0;
                q[tail++] = prev_p;
            }
        }
    }
}

bool is_solved(const Board& b, const StateKey& st) {
    for (int i = 0; i < b.num_boxes; i++) {
        if (!b.is_goal(st.boxes[i])) return false;
    }
    return true;
}

} // namespace

SolveResult verify_forward_bfs(const Board& b, const StateKey& start, uint32_t max_fwd_states) {
    SolveResult res;
    if (b.w == 0 || b.h == 0 || b.num_boxes == 0) return res;

    uint8_t dead[MAX_CELLS]{};
    compute_dead_squares(b, dead);

    FwdNode* queue = static_cast<FwdNode*>(glorp_malloc(sizeof(FwdNode) * max_fwd_states));
    StateHashSet visited(32768);

    uint8_t reach[MAX_CELLS]{};
    StateKey init_k = start;
    sort_boxes(init_k.boxes, b.num_boxes);
    init_k.player_norm = compute_reachable(b, init_k.boxes, b.num_boxes, start.player_norm, reach);

    uint32_t q_head = 0;
    uint32_t q_tail = 0;
    if (visited.insert(init_k)) {
        queue[q_tail++] = FwdNode{init_k, start.player_norm, 0};
    }

    while (q_head < q_tail) {
        FwdNode cur = queue[q_head++];
        res.explored++;

        if (is_solved(b, cur.state)) {
            res.solvable = true;
            res.min_pushes = cur.pushes;
            return res;
        }

        if (q_tail >= max_fwd_states) continue;

        bool occ[MAX_CELLS]{};
        for (int i = 0; i < b.num_boxes; i++) occ[cur.state.boxes[i]] = true;
        compute_reachable(b, cur.state.boxes, b.num_boxes, cur.actual_player, reach);

        for (int i = 0; i < b.num_boxes; i++) {
            uint8_t bpos = cur.state.boxes[i];
            int bx = bpos % b.w;
            int by = bpos / b.w;

            for (int d = 0; d < 4; d++) {
                int pl_x = bx - DX[d];
                int pl_y = by - DY[d];
                int dst_x = bx + DX[d];
                int dst_y = by + DY[d];
                if (!b.in_bounds(pl_x, pl_y) || !b.in_bounds(dst_x, dst_y)) continue;

                uint8_t pl_p = static_cast<uint8_t>(b.idx(pl_x, pl_y));
                uint8_t dst_p = static_cast<uint8_t>(b.idx(dst_x, dst_y));

                if (!reach[pl_p]) continue;
                if (!b.is_floor(dst_p) || occ[dst_p]) continue;

                if (dead[dst_p]) {
                    res.deadlock_pruned++;
                    continue;
                }

                StateKey next_k = cur.state;
                next_k.boxes[i] = dst_p;
                sort_boxes(next_k.boxes, b.num_boxes);

                uint8_t reach2[MAX_CELLS];
                next_k.player_norm = compute_reachable(b, next_k.boxes, b.num_boxes, bpos, reach2);

                if (visited.insert(next_k)) {
                    queue[q_tail++] = FwdNode{next_k, bpos, static_cast<uint16_t>(cur.pushes + 1)};
                    if (q_tail >= max_fwd_states) break;
                }
            }
            if (q_tail >= max_fwd_states) break;
        }
    }

    return res;
}

} // namespace soko
