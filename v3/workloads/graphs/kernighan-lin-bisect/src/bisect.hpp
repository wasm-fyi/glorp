#ifndef BISECT_HPP
#define BISECT_HPP

#include <stdint.h>
#include <stddef.h>

struct Netlist {
    uint32_t num_verts;
    uint32_t num_nets;
    int32_t max_gain;
    uint32_t *net_head;
    uint32_t *net_pins;
    int32_t *net_weight;
    uint32_t *vert_head;
    uint32_t *vert_nets;
};

struct BisectReport {
    int64_t initial_cut;
    int64_t final_cut;
    uint32_t count0;
    uint32_t count1;
    uint32_t passes_run;
    uint32_t total_moves;
    uint64_t digest;
};

struct GainBuckets {
    int32_t max_gain;
    uint32_t *head;
    uint32_t *prev;
    uint32_t *next;
    uint8_t *in_bucket;
    int32_t cur_max_idx;
    uint32_t count;

    void init(uint32_t n, int32_t mg);
    void reset();
    void insert(uint32_t v, int32_t g);
    void remove(uint32_t v, int32_t g);
    int32_t top_gain() const { return cur_max_idx - max_gain; }
    uint32_t peek_best() const;
};

struct BisectCtx {
    const Netlist *nl;
    uint8_t *side;
    uint8_t *locked;
    int32_t *gain;
    uint32_t *cnt0;
    uint32_t *cnt1;
    GainBuckets b0;
    GainBuckets b1;
    uint32_t *move_v;
    int64_t *move_cut;
    uint32_t count0;
    uint32_t min_c0;
    uint32_t max_c0;
    int64_t cur_cut;
    uint32_t passes_run;
    uint32_t total_moves;
};

extern "C" {
void bisect_throw_stagnant(int32_t cut);
int32_t bisect_try_passes(int32_t ctx_ptr, int32_t max_passes);
int32_t bisect_run_pass_cpp(int32_t ctx_ptr, int32_t pass_idx);
}

Netlist build_netlist(
    uint32_t num_verts,
    uint32_t num_nets,
    const uint32_t *net_sizes,
    const uint32_t *flat_pins,
    const int32_t *net_weights
);

int64_t exact_netlist_cut(const Netlist &nl, const uint8_t *side);
BisectReport run_kl_fm_bisect(const Netlist &nl, uint64_t seed);

#endif
