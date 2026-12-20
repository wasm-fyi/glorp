#include "vector.hpp"
#include <wasm_simd128.h>

namespace colvm {

static inline uint32_t next_pow2(uint32_t x) {
    uint32_t p = 16;
    while (p < x) p <<= 1;
    return p;
}

void HashJoinTable::build(const ColumnTable& tbl, uint32_t kcol, uint32_t pcol0, uint32_t pcol1) {
    build_tbl = &tbl;
    key_col = kcol;
    payload_col0 = pcol0;
    payload_col1 = pcol1;

    uint32_t n = tbl.num_rows;
    cap = next_pow2(n * 2u);
    ctrl = static_cast<uint8_t*>(glorp_malloc(cap + 16u));
    keys = static_cast<int32_t*>(glorp_malloc(cap * sizeof(int32_t)));
    row_ids = static_cast<uint32_t*>(glorp_malloc(cap * sizeof(uint32_t)));
    next_row = static_cast<int32_t*>(glorp_malloc(n * sizeof(int32_t)));

    memset(ctrl, 0x80, cap + 16u);

    alignas(16) uint32_t hashes[VECTOR_SIZE];
    const int32_t* kptr = tbl.col_i32[kcol];
    uint32_t mask = cap - 1u;

    for (uint32_t base = 0; base < n; base += VECTOR_SIZE) {
        uint16_t chunk_n = static_cast<uint16_t>((n - base) > VECTOR_SIZE ? VECTOR_SIZE : (n - base));
        hash_i32_simd(kptr + base, hashes, chunk_n);

        for (uint16_t j = 0; j < chunk_n; ++j) {
            uint32_t r = base + j;
            int32_t key = kptr[r];
            uint32_t h = hashes[j];
            uint8_t tag = static_cast<uint8_t>(h & 0x7Fu);
            uint32_t pos = (h >> 7) & mask;

            while (true) {
                uint8_t c = ctrl[pos];
                if (c == 0x80u) {
                    ctrl[pos] = tag;
                    if (pos < 16u) ctrl[cap + pos] = tag;
                    keys[pos] = key;
                    row_ids[pos] = r;
                    next_row[r] = -1;
                    break;
                }
                if (c == tag && keys[pos] == key) {
                    // Prepend into duplicate chain for 1-to-N join matches
                    next_row[r] = static_cast<int32_t>(row_ids[pos]);
                    row_ids[pos] = r;
                    break;
                }
                pos = (pos + 1u) & mask;
            }
        }
    }
}

uint16_t HashJoinTable::probe_chunk(
    const ColumnVector& probe_keys, const SelectionVector* in_sel, uint16_t in_count,
    uint16_t* out_probe_idx, uint32_t* out_build_row, uint32_t& cursor_pos, uint32_t& cursor_chain
) const {
    const uint16_t n = in_sel ? in_sel->count : in_count;
    if (cursor_pos >= n) return 0;

    alignas(16) int32_t flat_keys[VECTOR_SIZE];
    alignas(16) uint32_t hashes[VECTOR_SIZE];
    for (uint16_t i = cursor_pos; i < n; ++i) {
        uint16_t r = in_sel ? in_sel->idx[i] : i;
        flat_keys[i] = probe_keys.i32[r];
    }
    hash_i32_simd(flat_keys + cursor_pos, hashes + cursor_pos, static_cast<uint16_t>(n - cursor_pos));

    const uint32_t mask = cap - 1u;
    const v128_t v_empty = wasm_i8x16_splat(static_cast<int8_t>(0x80u));
    uint16_t emitted = 0;

    while (cursor_pos < n && emitted < VECTOR_SIZE) {
        if (cursor_chain != 0xFFFFFFFFu) {
            uint16_t pr = in_sel ? in_sel->idx[cursor_pos] : static_cast<uint16_t>(cursor_pos);
            out_probe_idx[emitted] = pr;
            out_build_row[emitted] = cursor_chain;
            emitted++;
            int32_t nxt = next_row[cursor_chain];
            if (nxt >= 0) {
                cursor_chain = static_cast<uint32_t>(nxt);
                continue;
            } else {
                cursor_chain = 0xFFFFFFFFu;
                cursor_pos++;
                continue;
            }
        }

        int32_t k = flat_keys[cursor_pos];
        uint32_t h = hashes[cursor_pos];
        uint8_t tag = static_cast<uint8_t>(h & 0x7Fu);
        v128_t v_tag = wasm_i8x16_splat(static_cast<int8_t>(tag));
        uint32_t pos = (h >> 7) & mask;
        bool matched = false;

        // Swiss-table 16-way SIMD128 tag probe
        for (uint32_t step = 0; step < cap; step += 16u) {
            v128_t group = wasm_v128_load(ctrl + pos);
            uint32_t tag_bits = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(group, v_tag)));
            while (tag_bits != 0) {
                uint32_t lane = static_cast<uint32_t>(__builtin_ctz(tag_bits));
                uint32_t slot = (pos + lane) & mask;
                if (keys[slot] == k) {
                    uint16_t pr = in_sel ? in_sel->idx[cursor_pos] : static_cast<uint16_t>(cursor_pos);
                    uint32_t br = row_ids[slot];
                    out_probe_idx[emitted] = pr;
                    out_build_row[emitted] = br;
                    emitted++;
                    int32_t nxt = next_row[br];
                    if (nxt >= 0) {
                        cursor_chain = static_cast<uint32_t>(nxt);
                    } else {
                        cursor_pos++;
                    }
                    matched = true;
                    break;
                }
                tag_bits &= tag_bits - 1u;
            }
            if (matched) break;
            uint32_t empty_bits = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(group, v_empty)));
            if (empty_bits != 0) {
                cursor_pos++;
                break;
            }
            pos = (pos + 16u) & mask;
        }
    }

    return emitted;
}

} // namespace colvm
