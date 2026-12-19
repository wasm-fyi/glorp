#pragma once
#include <stdint.h>

static constexpr uint32_t SAP_MAX_BODIES = 256;
static constexpr uint32_t SAP_WORDS = SAP_MAX_BODIES / 64;

struct AABB {
    float min[3];
    float max[3];
};

struct Endpoint {
    float val;
    uint16_t box;
    uint8_t is_max;
    uint8_t pad;
};

struct SapStats {
    uint32_t swaps;
    uint32_t x_candidates;
    uint32_t pairs_3d;
    uint64_t pair_hash;
};

struct SweepAndPrune1D {
    uint32_t count;
    AABB boxes[SAP_MAX_BODIES];
    Endpoint endpoints[SAP_MAX_BODIES * 2];
    // Symmetric upper-triangular bitset of active 1D X-axis overlaps (a < b)
    uint64_t x_overlap[SAP_MAX_BODIES][SAP_WORDS];

    void init(uint32_t n);
    void build_initial();
    SapStats update_and_query();

    inline void set_pair_x(uint32_t a, uint32_t b, bool active) {
        if (a == b) return;
        if (a > b) {
            uint32_t t = a;
            a = b;
            b = t;
        }
        uint64_t mask = 1ULL << (b & 63u);
        if (active) {
            x_overlap[a][b >> 6] |= mask;
        } else {
            x_overlap[a][b >> 6] &= ~mask;
        }
    }

    inline bool has_pair_x(uint32_t a, uint32_t b) const {
        if (a == b) return false;
        if (a > b) {
            uint32_t t = a;
            a = b;
            b = t;
        }
        return (x_overlap[a][b >> 6] & (1ULL << (b & 63u))) != 0;
    }
};
