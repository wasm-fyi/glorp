#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/* Must match HotNode layout in hot_types.nim */
typedef struct {
    uint8_t numEntries;
    uint8_t numDiscBits;
    uint16_t minBitPos;
    uint16_t maxBitPos;
    uint16_t _pad;
    uint16_t discBits[32];
    uint32_t prefixMasks[32];
    uint32_t prefixBits[32];
    uint32_t children[32]; /* tagged: (id << 1) | 1 = leaf, (id << 1) = internal node */
} HotNodeC;

uint32_t hot_extract_bits_c(const uint8_t *key, uint32_t key_len, const uint16_t *disc_bits, uint32_t num_bits) {
    uint32_t out = 0u;
    for (uint32_t b = 0; b < num_bits; b++) {
        uint16_t bit_pos = disc_bits[b];
        uint32_t byte_idx = (uint32_t)(bit_pos >> 3);
        uint32_t bit_in_byte = 7u - (uint32_t)(bit_pos & 7u);
        uint32_t v = (byte_idx < key_len) ? (((uint32_t)key[byte_idx] >> bit_in_byte) & 1u) : 0u;
        out |= (v << b);
    }
    return out;
}

/* Relaxed-SIMD parallel match across up to 32 prefix (mask, bits) entries */
int32_t hot_simd_match_child(
    uint32_t query_mask,
    const uint32_t *prefix_masks,
    const uint32_t *prefix_bits,
    uint32_t num_entries
) {
    v128_t vq = wasm_i32x4_splat((int32_t)query_mask);
    v128_t idx_base = wasm_i32x4_make(0, 1, 2, 3);
    v128_t idx_step = wasm_i32x4_splat(4);
    v128_t best_idx = wasm_i32x4_splat(-1);

    for (uint32_t i = 0; i < num_entries; i += 4) {
        v128_t vm = wasm_v128_load(prefix_masks + i);
        v128_t vb = wasm_v128_load(prefix_bits + i);
        v128_t masked = wasm_v128_and(vq, vm);
        v128_t eq = wasm_i32x4_eq(masked, vb);

        /* Mask out lanes >= num_entries */
        v128_t valid = wasm_i32x4_lt(idx_base, wasm_i32x4_splat((int32_t)num_entries));
        v128_t hit = wasm_v128_and(eq, valid);
        best_idx = wasm_i32x4_relaxed_laneselect(idx_base, best_idx, hit);
        idx_base = wasm_i32x4_add(idx_base, idx_step);
    }

    int32_t lanes[4];
    wasm_v128_store(lanes, best_idx);
    int32_t res = lanes[0];
    if (lanes[1] > res) res = lanes[1];
    if (lanes[2] > res) res = lanes[2];
    if (lanes[3] > res) res = lanes[3];
    return res;
}

/* Tail-recursive compound-node descent using Wasm 3.0 return_call */
__attribute__((noinline))
uint32_t hot_descend_tail(
    const HotNodeC *nodes,
    uint32_t cur_tagged,
    const uint8_t *key,
    uint32_t key_len
) {
    if ((cur_tagged & 1u) != 0u || cur_tagged == 0u) {
        return cur_tagged;
    }
    uint32_t node_id = cur_tagged >> 1;
    const HotNodeC *n = &nodes[node_id];
    uint32_t qmask = hot_extract_bits_c(key, key_len, n->discBits, n->numDiscBits);
    int32_t cidx = hot_simd_match_child(qmask, n->prefixMasks, n->prefixBits, n->numEntries);
    if (cidx < 0) return 0u;
    uint32_t next_tagged = n->children[cidx];
    __attribute__((musttail))
    return hot_descend_tail(nodes, next_tagged, key, key_len);
}
