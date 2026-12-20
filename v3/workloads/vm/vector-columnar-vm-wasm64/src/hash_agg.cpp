#include "vector.hpp"
#include <wasm_simd128.h>

namespace colvm {

void HashAggTable::init(uint32_t capacity, uint32_t max_groups) {
    cap = capacity;
    ctrl = static_cast<uint8_t*>(glorp_malloc(cap + 16u));
    group_slot = static_cast<uint32_t*>(glorp_malloc(cap * sizeof(uint32_t)));
    groups = static_cast<AggGroup*>(glorp_malloc(max_groups * sizeof(AggGroup)));
    memset(ctrl, 0x80, cap + 16u);
    num_groups = 0;
}

static inline uint32_t hash_pair_i32(int32_t k0, int32_t k1) {
    uint32_t h = static_cast<uint32_t>(k0) * 0x9e3779b1u ^ static_cast<uint32_t>(k1) * 0x85ebca6bu;
    h ^= h >> 16;
    h *= 0xc2b2ae35u;
    h ^= h >> 13;
    return h;
}

void HashAggTable::aggregate_chunk(
    const ColumnVector& k0, const ColumnVector& k1,
    const ColumnVector& qty, const ColumnVector& dprice, const ColumnVector& charge,
    const SelectionVector* sel, uint16_t count
) {
    const uint16_t n = sel ? sel->count : count;
    if (n == 0) return;

    alignas(16) int32_t comb_keys[VECTOR_SIZE];
    alignas(16) uint32_t hashes[VECTOR_SIZE];
    for (uint16_t i = 0; i < n; ++i) {
        uint16_t r = sel ? sel->idx[i] : i;
        comb_keys[i] = static_cast<int32_t>(hash_pair_i32(k0.i32[r], k1.i32[r]));
    }
    hash_i32_simd(comb_keys, hashes, n);

    const uint32_t mask = cap - 1u;
    const v128_t v_empty = wasm_i8x16_splat(static_cast<int8_t>(0x80u));

    for (uint16_t i = 0; i < n; ++i) {
        uint16_t r = sel ? sel->idx[i] : i;
        int32_t key0 = k0.i32[r];
        int32_t key1 = k1.i32[r];
        uint32_t h = hashes[i];
        uint8_t tag = static_cast<uint8_t>(h & 0x7Fu);
        v128_t v_tag = wasm_i8x16_splat(static_cast<int8_t>(tag));
        uint32_t pos = (h >> 7) & mask;

        uint32_t gid = 0xFFFFFFFFu;
        while (gid == 0xFFFFFFFFu) {
            v128_t group = wasm_v128_load(ctrl + pos);
            uint32_t tag_bits = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(group, v_tag)));
            while (tag_bits != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(tag_bits));
                uint32_t slot = (pos + lane) & mask;
                uint32_t g = group_slot[slot];
                if (groups[g].key0 == key0 && groups[g].key1 == key1) {
                    gid = g;
                    break;
                }
                tag_bits &= tag_bits - 1u;
            }
            if (gid != 0xFFFFFFFFu) break;

            uint32_t empty_bits = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(group, v_empty)));
            if (empty_bits != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(empty_bits));
                uint32_t slot = (pos + lane) & mask;
                gid = num_groups++;
                ctrl[slot] = tag;
                if (slot < 16u) ctrl[cap + slot] = tag;
                group_slot[slot] = gid;
                groups[gid] = AggGroup{
                    key0, key1, 0, 0.0, 0.0,
                    2147483647, -2147483647 - 1, 0
                };
                break;
            }
            pos = (pos + 16u) & mask;
        }

        AggGroup& grp = groups[gid];
        int32_t q = qty.i32[r];
        grp.sum_qty += q;
        grp.sum_disc_price += static_cast<double>(dprice.f32[r]);
        grp.sum_charge += static_cast<double>(charge.f32[r]);
        if (q < grp.min_qty) grp.min_qty = q;
        if (q > grp.max_qty) grp.max_qty = q;
        grp.count += 1;
    }
}

} // namespace colvm
