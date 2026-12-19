#ifndef SIMD_IC_H
#define SIMD_IC_H

#include <stdint.h>

/* Multi-value return structs (emitted as multi-value Wasm signatures!) */
typedef struct {
    int32_t found;
    int32_t slot;
} PicProbeRet;

typedef struct {
    int32_t found;
    int32_t dst_map;
    int32_t slot;
} StoreIcRet;

/* 4-way SIMD128 polymorphic inline cache probe for LoadIC */
PicProbeRet pic_probe_4x(const uint32_t *pic_maps, const uint32_t *pic_slots, uint32_t target_map, uint32_t entry_count);

/* 4-way SIMD128 polymorphic inline cache probe for StoreIC (in-place or transition edge) */
StoreIcRet store_ic_probe_4x(const uint32_t *src_maps, const uint32_t *dst_maps, const uint32_t *slots, uint32_t cur_map, uint32_t entry_count);

/* 4-way SIMD128 hidden-class property descriptor table lookup */
PicProbeRet shape_find_prop_simd(const uint32_t *prop_keys, uint32_t prop_count, uint32_t target_key);

/* SIMD128 128-bit accelerated slot block copy */
void simd_copy_i64_slots(int64_t *dst, const int64_t *src, uint32_t count);

#endif /* SIMD_IC_H */
