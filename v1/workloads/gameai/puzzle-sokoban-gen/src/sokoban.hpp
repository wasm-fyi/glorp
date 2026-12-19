#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace soko {

static constexpr int MAX_W = 10;
static constexpr int MAX_H = 10;
static constexpr int MAX_CELLS = MAX_W * MAX_H;
static constexpr int MAX_BOXES = 4;

enum Cell : uint8_t {
    WALL = 0,
    FLOOR = 1,
    GOAL = 2,
};

struct Board {
    int w = 0;
    int h = 0;
    int num_boxes = 0;
    uint8_t cells[MAX_CELLS]{};
    uint8_t goals[MAX_BOXES]{};

    int idx(int x, int y) const { return y * w + x; }
    bool in_bounds(int x, int y) const { return x >= 0 && x < w && y >= 0 && y < h; }
    bool is_floor(int pos) const { return cells[pos] != WALL; }
    bool is_goal(int pos) const { return cells[pos] == GOAL; }
};

struct StateKey {
    uint8_t boxes[MAX_BOXES]{};
    uint8_t player_norm = 0;
    uint8_t num_boxes = 0;

    bool operator==(const StateKey& o) const {
        if (player_norm != o.player_norm || num_boxes != o.num_boxes) return false;
        for (int i = 0; i < num_boxes; i++) {
            if (boxes[i] != o.boxes[i]) return false;
        }
        return true;
    }
};

struct GeneratedPuzzle {
    Board board;
    StateKey start_state;
    uint16_t pull_depth = 0;
    uint16_t box_switches = 0;
    uint16_t boxes_off_goals = 0;
    uint32_t reverse_explored = 0;
    int32_t difficulty_score = 0;
};

struct SolveResult {
    bool solvable = false;
    uint16_t min_pushes = 0;
    uint32_t explored = 0;
    uint32_t deadlock_pruned = 0;
};

// Directions: Up, Down, Left, Right
static constexpr int DX[4] = { 0, 0, -1, 1 };
static constexpr int DY[4] = { -1, 1, 0, 0 };

inline void sort_boxes(uint8_t* boxes, int n) {
    for (int i = 1; i < n; i++) {
        uint8_t v = boxes[i];
        int j = i - 1;
        while (j >= 0 && boxes[j] > v) {
            boxes[j + 1] = boxes[j];
            j--;
        }
        boxes[j + 1] = v;
    }
}

inline uint64_t hash_state_key(const StateKey& k) {
    uint64_t h = 0x9e3779b97f4a7c15ULL ^ k.player_norm;
    for (int i = 0; i < k.num_boxes; i++) {
        h ^= static_cast<uint64_t>(k.boxes[i]) << (8 * (i + 1));
        h *= 0xbf58476d1ce4e5b9ULL;
    }
    h ^= h >> 30;
    h *= 0x94d049bb133111ebULL;
    return h ^ (h >> 31);
}

// Compute player reachability bitmask / array and canonical min reachable square.
inline uint8_t compute_reachable(
    const Board& b,
    const uint8_t* boxes,
    int num_boxes,
    uint8_t player_start,
    uint8_t* reachable_out
) {
    for (int i = 0; i < b.w * b.h; i++) reachable_out[i] = 0;
    bool occupied[MAX_CELLS]{};
    for (int i = 0; i < num_boxes; i++) occupied[boxes[i]] = true;

    if (!b.is_floor(player_start) || occupied[player_start]) return player_start;

    uint8_t q[MAX_CELLS];
    int head = 0, tail = 0;
    q[tail++] = player_start;
    reachable_out[player_start] = 1;
    uint8_t min_pos = player_start;

    while (head < tail) {
        uint8_t p = q[head++];
        int px = p % b.w;
        int py = p / b.w;
        for (int d = 0; d < 4; d++) {
            int nx = px + DX[d];
            int ny = py + DY[d];
            if (!b.in_bounds(nx, ny)) continue;
            uint8_t np = static_cast<uint8_t>(ny * b.w + nx);
            if (!reachable_out[np] && b.is_floor(np) && !occupied[np]) {
                reachable_out[np] = 1;
                if (np < min_pos) min_pos = np;
                q[tail++] = np;
            }
        }
    }
    return min_pos;
}

class StateHashSet {
public:
    explicit StateHashSet(uint32_t capacity_pow2) : cap_(capacity_pow2), mask_(capacity_pow2 - 1) {
        slots_ = static_cast<Slot*>(glorp_calloc(cap_, sizeof(Slot)));
    }

    bool insert(const StateKey& key) {
        uint64_t h = hash_state_key(key);
        uint32_t idx = static_cast<uint32_t>(h) & mask_;
        for (uint32_t probe = 0; probe < cap_; probe++) {
            Slot& s = slots_[idx];
            if (!s.used) {
                s.used = 1;
                s.key = key;
                count_++;
                return true;
            }
            if (s.key == key) return false;
            idx = (idx + 1) & mask_;
        }
        return false;
    }

    uint32_t size() const { return count_; }

private:
    struct Slot {
        StateKey key;
        uint8_t used;
    };
    Slot* slots_ = nullptr;
    uint32_t cap_ = 0;
    uint32_t mask_ = 0;
    uint32_t count_ = 0;
};

GeneratedPuzzle generate_puzzle(int w, int h, int num_boxes, uint64_t seed, uint32_t max_rev_states);
SolveResult verify_forward_bfs(const Board& b, const StateKey& start, uint32_t max_fwd_states);

} // namespace soko
