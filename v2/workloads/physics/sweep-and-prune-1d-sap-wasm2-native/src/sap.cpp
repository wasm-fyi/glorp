#include "sap.hpp"
#include "glorp_shim.h"

static inline bool endpoint_less(const Endpoint& a, const Endpoint& b) {
    if (a.val != b.val) return a.val < b.val;
    if (a.is_max != b.is_max) return a.is_max < b.is_max; // MIN before MAX on tie
    return a.box < b.box;
}

void SweepAndPrune1D::init(uint32_t n) {
    count = (n > SAP_MAX_BODIES) ? SAP_MAX_BODIES : n;
    for (uint32_t i = 0; i < count; i++) {
        for (uint32_t w = 0; w < SAP_WORDS; w++) {
            x_overlap[i][w] = 0;
        }
    }
}

void SweepAndPrune1D::build_initial() {
    for (uint32_t i = 0; i < count; i++) {
        endpoints[2 * i] = {boxes[i].min[0], (uint16_t)i, 0, 0};
        endpoints[2 * i + 1] = {boxes[i].max[0], (uint16_t)i, 1, 0};
        for (uint32_t w = 0; w < SAP_WORDS; w++) {
            x_overlap[i][w] = 0;
        }
    }

    uint32_t total = count * 2;
    for (uint32_t i = 1; i < total; i++) {
        Endpoint key = endpoints[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && endpoint_less(key, endpoints[j])) {
            endpoints[j + 1] = endpoints[j];
            j--;
        }
        endpoints[j + 1] = key;
    }

    // Single linear sweep to populate active X-overlap bitset
    uint64_t active_mask[SAP_WORDS]{};
    for (uint32_t i = 0; i < total; i++) {
        uint32_t box = endpoints[i].box;
        if (endpoints[i].is_max == 0) {
            for (uint32_t w = 0; w < SAP_WORDS; w++) {
                uint64_t bits = active_mask[w];
                while (bits) {
                    uint32_t bit = (uint32_t)__builtin_ctzll(bits);
                    uint32_t other = (w << 6) + bit;
                    set_pair_x(box, other, true);
                    bits &= bits - 1;
                }
            }
            active_mask[box >> 6] |= 1ULL << (box & 63u);
        } else {
            active_mask[box >> 6] &= ~(1ULL << (box & 63u));
        }
    }
}

SapStats SweepAndPrune1D::update_and_query() {
    uint32_t total = count * 2;
    // Refresh endpoint coordinates from updated AABBs
    for (uint32_t i = 0; i < total; i++) {
        uint32_t b = endpoints[i].box;
        endpoints[i].val = (endpoints[i].is_max == 0) ? boxes[b].min[0] : boxes[b].max[0];
    }

    // Temporal-coherent insertion sort maintaining incremental X-overlap bitset
    uint32_t swaps = 0;
    for (uint32_t i = 1; i < total; i++) {
        Endpoint key = endpoints[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && endpoint_less(key, endpoints[j])) {
            Endpoint left = endpoints[j];
            if (key.box != left.box) {
                if (key.is_max == 0 && left.is_max == 1) {
                    // MIN(key) moved left past MAX(left) => overlap starts
                    set_pair_x(key.box, left.box, true);
                } else if (key.is_max == 1 && left.is_max == 0) {
                    // MAX(key) moved left past MIN(left) => overlap ends
                    set_pair_x(key.box, left.box, false);
                }
            }
            endpoints[j + 1] = left;
            j--;
            swaps++;
        }
        endpoints[j + 1] = key;
    }

    // Enumerate candidate X pairs from bitset and filter by Y & Z overlap
    uint32_t x_cands = 0;
    uint32_t pairs_3d = 0;
    uint64_t ph = glorp_fnv1a64_init();
    uint32_t words = (count + 63u) >> 6;

    for (uint32_t a = 0; a < count; a++) {
        const AABB& ba = boxes[a];
        for (uint32_t w = (a >> 6); w < words; w++) {
            uint64_t bits = x_overlap[a][w];
            while (bits) {
                uint32_t bit = (uint32_t)__builtin_ctzll(bits);
                uint32_t b = (w << 6) + bit;
                bits &= bits - 1;
                if (b <= a || b >= count) continue;

                x_cands++;
                const AABB& bb = boxes[b];
                if (ba.min[1] <= bb.max[1] && bb.min[1] <= ba.max[1] &&
                    ba.min[2] <= bb.max[2] && bb.min[2] <= ba.max[2]) {
                    pairs_3d++;
                    ph = glorp_fnv1a64_u64(ph, ((uint64_t)a << 16) | b);
                }
            }
        }
    }

    return {swaps, x_cands, pairs_3d, ph};
}
