#include "wavenet.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace wavenet {

static inline float next_weight(uint64_t *rng, float scale) {
    uint64_t z = glorp_splitmix64(rng);
    float u = static_cast<float>(z >> 40) * (1.0f / static_cast<float>(1u << 24));
    return (u - 0.5f) * 2.0f * scale;
}

static inline float fast_tanh(float x) {
    if (x > 10.0f) return 1.0f;
    if (x < -10.0f) return -1.0f;
    if (x >= 0.0f) {
        float e = expf(-2.0f * x);
        return (1.0f - e) / (1.0f + e);
    } else {
        float e = expf(2.0f * x);
        return (e - 1.0f) / (e + 1.0f);
    }
}

static inline float fast_sigmoid(float x) {
    if (x > 18.0f) return 1.0f;
    if (x < -18.0f) return 0.0f;
    return 1.0f / (1.0f + expf(-x));
}

void DilatedRingBuffer::init(uint32_t d) {
    dilation = d;
    capacity = (KERNEL_K - 1u) * d + 1u;
    head = 0;
    buf = static_cast<float *>(glorp_calloc(capacity * RES_CH, sizeof(float)));
}

void DilatedRingBuffer::reset() {
    head = 0;
    if (buf) {
        memset(buf, 0, capacity * RES_CH * sizeof(float));
    }
}

void DilatedRingBuffer::push(const float *x_in) {
    head = (head + 1u) % capacity;
    memcpy(buf + head * RES_CH, x_in, RES_CH * sizeof(float));
}

const float *DilatedRingBuffer::tap(uint32_t k_back) const {
    uint32_t offset = k_back * dilation;
    uint32_t idx = (head + capacity - (offset % capacity)) % capacity;
    return buf + idx * RES_CH;
}

void WaveNetModel::init(uint64_t seed) {
    uint64_t rng = seed;

    for (uint32_t o = 0; o < RES_CH; o++) {
        b_in_[o] = next_weight(&rng, 0.05f);
        for (uint32_t i = 0; i < IN_CH; i++) {
            w_in_[o * IN_CH + i] = next_weight(&rng, 0.45f);
        }
    }

    for (uint32_t l = 0; l < NUM_LAYERS; l++) {
        WaveNetBlock &blk = blocks_[l];
        uint32_t stage = l % LAYERS_PER_STACK;
        uint32_t d = 1u << stage;
        blk.dilation = d;
        blk.ring.init(d);

        const size_t k_elems = KERNEL_K * RES_CH * RES_CH;
        blk.w_filter = static_cast<float *>(glorp_malloc(k_elems * sizeof(float)));
        blk.w_gate = static_cast<float *>(glorp_malloc(k_elems * sizeof(float)));
        const float k_scale = 0.22f;
        for (size_t i = 0; i < k_elems; i++) {
            blk.w_filter[i] = next_weight(&rng, k_scale);
            blk.w_gate[i] = next_weight(&rng, k_scale);
        }

        for (uint32_t c = 0; c < RES_CH; c++) {
            blk.b_filter[c] = next_weight(&rng, 0.05f);
            blk.b_gate[c] = next_weight(&rng, 0.05f);
            blk.b_res[c] = next_weight(&rng, 0.02f);
            for (uint32_t j = 0; j < RES_CH; j++) {
                blk.w_res[c * RES_CH + j] = next_weight(&rng, 0.18f);
            }
        }
        for (uint32_t s = 0; s < SKIP_CH; s++) {
            blk.b_skip[s] = next_weight(&rng, 0.03f);
            for (uint32_t j = 0; j < RES_CH; j++) {
                blk.w_skip[s * RES_CH + j] = next_weight(&rng, 0.20f);
            }
        }
    }

    for (uint32_t r = 0; r < RES_CH; r++) {
        b_post1_[r] = next_weight(&rng, 0.04f);
        for (uint32_t s = 0; s < SKIP_CH; s++) {
            w_post1_[r * SKIP_CH + s] = next_weight(&rng, 0.22f);
        }
    }

    for (uint32_t o = 0; o < OUT_CH; o++) {
        b_post2_[o] = next_weight(&rng, 0.03f);
        for (uint32_t r = 0; r < RES_CH; r++) {
            w_post2_[o * RES_CH + r] = next_weight(&rng, 0.28f);
        }
    }
}

void WaveNetModel::reset_state() {
    for (uint32_t l = 0; l < NUM_LAYERS; l++) {
        blocks_[l].ring.reset();
    }
}

void WaveNetModel::forward_step(const float x_in[IN_CH], float out_logits[OUT_CH], float *out_skip_l1) {
    float cur[RES_CH];
    float next_res[RES_CH];
    float skip_acc[SKIP_CH];
    memset(skip_acc, 0, sizeof(skip_acc));

    for (uint32_t c = 0; c < RES_CH; c++) {
        float acc = b_in_[c];
        for (uint32_t i = 0; i < IN_CH; i++) {
            acc += w_in_[c * IN_CH + i] * x_in[i];
        }
        cur[c] = acc;
    }

    for (uint32_t l = 0; l < NUM_LAYERS; l++) {
        WaveNetBlock &blk = blocks_[l];
        blk.ring.push(cur);

        const float *t0 = blk.ring.tap(0);
        const float *t1 = blk.ring.tap(1);
        const float *t2 = blk.ring.tap(2);
        const float *taps[KERNEL_K] = { t0, t1, t2 };

        float gated[RES_CH];
        for (uint32_t oc = 0; oc < RES_CH; oc++) {
            float af = blk.b_filter[oc];
            float ag = blk.b_gate[oc];
            for (uint32_t k = 0; k < KERNEL_K; k++) {
                const float *xp = taps[k];
                const float *wf = blk.w_filter + (k * RES_CH + oc) * RES_CH;
                const float *wg = blk.w_gate + (k * RES_CH + oc) * RES_CH;
                for (uint32_t ic = 0; ic < RES_CH; ic++) {
                    const float xv = xp[ic];
                    af += wf[ic] * xv;
                    ag += wg[ic] * xv;
                }
            }
            gated[oc] = fast_tanh(af) * fast_sigmoid(ag);
        }

        for (uint32_t oc = 0; oc < RES_CH; oc++) {
            float r = blk.b_res[oc];
            const float *wr = blk.w_res + oc * RES_CH;
            for (uint32_t ic = 0; ic < RES_CH; ic++) {
                r += wr[ic] * gated[ic];
            }
            next_res[oc] = cur[oc] + r;
        }

        for (uint32_t sc = 0; sc < SKIP_CH; sc++) {
            float sk = blk.b_skip[sc];
            const float *ws = blk.w_skip + sc * RES_CH;
            for (uint32_t ic = 0; ic < RES_CH; ic++) {
                sk += ws[ic] * gated[ic];
            }
            skip_acc[sc] += sk;
        }

        memcpy(cur, next_res, sizeof(cur));
    }

    float skip_l1 = 0.0f;
    float post1[RES_CH];
    for (uint32_t sc = 0; sc < SKIP_CH; sc++) {
        float v = skip_acc[sc];
        skip_l1 += (v >= 0.0f ? v : -v);
        skip_acc[sc] = v > 0.0f ? v : 0.0f; /* ReLU */
    }
    if (out_skip_l1) {
        *out_skip_l1 = skip_l1;
    }

    for (uint32_t r = 0; r < RES_CH; r++) {
        float a = b_post1_[r];
        const float *wp = w_post1_ + r * SKIP_CH;
        for (uint32_t sc = 0; sc < SKIP_CH; sc++) {
            a += wp[sc] * skip_acc[sc];
        }
        post1[r] = a > 0.0f ? a : 0.0f; /* ReLU */
    }

    for (uint32_t o = 0; o < OUT_CH; o++) {
        float a = b_post2_[o];
        const float *wp = w_post2_ + o * RES_CH;
        for (uint32_t r = 0; r < RES_CH; r++) {
            a += wp[r] * post1[r];
        }
        out_logits[o] = a;
    }
}

} // namespace wavenet
