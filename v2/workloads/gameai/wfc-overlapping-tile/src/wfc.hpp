#pragma once

#include <stdint.h>
#include <stddef.h>

namespace wfc {

constexpr int kPatN = 3;
constexpr int kMaxPatterns = 128;
constexpr int kOutW = 24;
constexpr int kOutH = 24;
constexpr int kOutCells = kOutW * kOutH;

struct Mask128 {
    uint64_t lo;
    uint64_t hi;
};

struct Pattern {
    uint8_t tiles[kPatN * kPatN];
    uint32_t weight;
    float w_log_w;
};

struct OverlappingModel {
    int num_patterns;
    Pattern patterns[kMaxPatterns];
    // compat[dir][p]: 128-bit mask of patterns q allowed at neighbor in direction dir
    // dir: 0=Right (+1,0), 1=Left (-1,0), 2=Down (0,+1), 3=Up (0,-1)
    Mask128 compat[4][kMaxPatterns];
    Mask128 all_mask;
    uint32_t total_weight;
    float total_w_log_w;
    float base_entropy;
};

struct WaveCell {
    Mask128 mask;
    int count;
    uint32_t sum_w;
    float sum_w_log_w;
    float entropy;
};

struct HeapNode {
    float entropy;
    int cell_idx;
};

class WfcSolver {
public:
    explicit WfcSolver(const OverlappingModel &model);

    bool solve(uint64_t seed, int max_attempts);
    bool verify_output() const;
    uint64_t hash_output(uint64_t seed) const;
    int attempts_used() const { return last_attempts_; }

private:
    const OverlappingModel &model_;
    WaveCell *cells_;
    HeapNode *heap_;
    int heap_size_;
    int *ac3_stack_;
    int ac3_top_;
    uint8_t *out_tiles_;
    int last_attempts_;

    void reset_wave();
    void heap_push(float entropy, int cell_idx);
    HeapNode heap_pop();
    bool observe(int cell_idx, uint64_t &rng);
    bool propagate();
    void recompute_cell_stats(int cell_idx, uint64_t jitter_bits);
};

void build_model_from_exemplar(const uint8_t *grid, int w, int h, bool periodic,
                               bool include_symmetries, OverlappingModel &out);

} // namespace wfc
