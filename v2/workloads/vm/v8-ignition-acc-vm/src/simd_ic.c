#include "simd_ic.h"
#include <wasm_simd128.h>

__attribute__((noinline))
PicProbeRet pic_probe_4x(const uint32_t *pic_maps, const uint32_t *pic_slots, uint32_t target_map, uint32_t entry_count) {
    PicProbeRet ret = { 0, -1 };
    v128_t maps_vec = wasm_v128_load(pic_maps);
    v128_t target_vec = wasm_i32x4_splat((int32_t)target_map);
    v128_t eq = wasm_i32x4_eq(maps_vec, target_vec);
    uint32_t mask = (uint32_t)wasm_i32x4_bitmask(eq);
    uint32_t valid_mask = (entry_count >= 4u) ? 0x0Fu : ((1u << entry_count) - 1u);
    mask &= valid_mask;
    if (mask != 0) {
        int32_t idx = __builtin_ctz(mask);
        ret.found = 1;
        ret.slot = (int32_t)pic_slots[idx];
    }
    return ret;
}

__attribute__((noinline))
StoreIcRet store_ic_probe_4x(const uint32_t *src_maps, const uint32_t *dst_maps, const uint32_t *slots, uint32_t cur_map, uint32_t entry_count) {
    StoreIcRet ret = { 0, 0, -1 };
    v128_t maps_vec = wasm_v128_load(src_maps);
    v128_t target_vec = wasm_i32x4_splat((int32_t)cur_map);
    v128_t eq = wasm_i32x4_eq(maps_vec, target_vec);
    uint32_t mask = (uint32_t)wasm_i32x4_bitmask(eq);
    uint32_t valid_mask = (entry_count >= 4u) ? 0x0Fu : ((1u << entry_count) - 1u);
    mask &= valid_mask;
    if (mask != 0) {
        int32_t idx = __builtin_ctz(mask);
        ret.found = 1;
        ret.dst_map = (int32_t)dst_maps[idx];
        ret.slot = (int32_t)slots[idx];
    }
    return ret;
}

__attribute__((noinline))
PicProbeRet shape_find_prop_simd(const uint32_t *prop_keys, uint32_t prop_count, uint32_t target_key) {
    PicProbeRet ret = { 0, -1 };
    v128_t target_vec = wasm_i32x4_splat((int32_t)target_key);
    for (uint32_t base = 0; base < prop_count; base += 4u) {
        v128_t keys = wasm_v128_load(prop_keys + base);
        v128_t eq = wasm_i32x4_eq(keys, target_vec);
        uint32_t mask = (uint32_t)wasm_i32x4_bitmask(eq);
        uint32_t rem = prop_count - base;
        uint32_t valid = (rem >= 4u) ? 0x0Fu : ((1u << rem) - 1u);
        mask &= valid;
        if (mask != 0) {
            ret.found = 1;
            ret.slot = (int32_t)(base + (uint32_t)__builtin_ctz(mask));
            return ret;
        }
    }
    return ret;
}

__attribute__((noinline))
void simd_copy_i64_slots(int64_t *dst, const int64_t *src, uint32_t count) {
    uint32_t i = 0;
    for (; i + 2u <= count; i += 2u) {
        v128_t v = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, v);
    }
    for (; i < count; i++) {
        dst[i] = src[i];
    }
}
