#pragma once

#include <stdint.h>
#include <stddef.h>

namespace wavenet {

constexpr uint32_t IN_CH = 2;
constexpr uint32_t RES_CH = 16;
constexpr uint32_t SKIP_CH = 24;
constexpr uint32_t OUT_CH = 4;
constexpr uint32_t KERNEL_K = 3;
constexpr uint32_t NUM_STACKS = 2;
constexpr uint32_t LAYERS_PER_STACK = 5;
constexpr uint32_t NUM_LAYERS = NUM_STACKS * LAYERS_PER_STACK;

struct DilatedRingBuffer {
    uint32_t dilation = 1;
    uint32_t capacity = 1;
    uint32_t head = 0;
    float *buf = nullptr; /* [capacity * RES_CH] */

    void init(uint32_t d);
    void reset();
    void push(const float *x_in);
    const float *tap(uint32_t k_back) const;
};

struct WaveNetBlock {
    uint32_t dilation = 1;
    DilatedRingBuffer ring;

    /* [KERNEL_K * RES_CH * RES_CH] */
    float *w_filter = nullptr;
    float *w_gate = nullptr;
    float b_filter[RES_CH]{};
    float b_gate[RES_CH]{};

    /* 1x1 projections */
    float w_res[RES_CH * RES_CH]{};
    float b_res[RES_CH]{};
    float w_skip[SKIP_CH * RES_CH]{};
    float b_skip[SKIP_CH]{};
};

class WaveNetModel {
public:
    void init(uint64_t seed);
    void reset_state();
    void forward_step(const float x_in[IN_CH], float out_logits[OUT_CH], float *out_skip_l1);

private:
    float w_in_[RES_CH * IN_CH]{};
    float b_in_[RES_CH]{};
    WaveNetBlock blocks_[NUM_LAYERS]{};
    float w_post1_[RES_CH * SKIP_CH]{};
    float b_post1_[RES_CH]{};
    float w_post2_[OUT_CH * RES_CH]{};
    float b_post2_[OUT_CH]{};
};

} // namespace wavenet
