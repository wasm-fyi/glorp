#include "page.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>
#include <string.h>

void page_init(BTreePage* p, uint32_t page_id, PageType type, uint8_t level) {
    memset(p, 0, PAGE_SIZE);
    p->hdr.page_id = page_id;
    p->hdr.lsn = 1;
    p->hdr.right_or_next = INVALID_PAGE;
    p->hdr.prev_leaf = INVALID_PAGE;
    p->hdr.count = 0;
    p->hdr.heap_top = PAGE_SIZE;
    p->hdr.type = static_cast<uint8_t>(type);
    p->hdr.level = level;
    p->hdr.fragmented = 0;
    page_update_checksum(p);
}

void page_update_checksum(BTreePage* p) {
    p->hdr.checksum = 0;
    p->hdr.checksum = XXH64(p, PAGE_SIZE, 0x9e3779b97f4a7c15ULL);
}

bool page_verify_checksum(const BTreePage* p) {
    uint64_t saved = p->hdr.checksum;
    BTreePage tmp;
    memcpy(&tmp, p, PAGE_SIZE);
    tmp.hdr.checksum = 0;
    uint64_t calc = XXH64(&tmp, PAGE_SIZE, 0x9e3779b97f4a7c15ULL);
    return saved == calc;
}

uint32_t page_simd_lower_bound(const BTreePage* p, int32_t target) {
    const uint32_t n = p->hdr.count;
    if (n == 0) return 0;

    // Coarse SIMD128 4-way probe stride, then fine SIMD 4-key block check
    uint32_t lo = 0;
    uint32_t hi = n;
    while (hi - lo > 16) {
        uint32_t step = (hi - lo) >> 2;
        uint32_t i0 = lo + step;
        uint32_t i1 = lo + step * 2;
        uint32_t i2 = lo + step * 3;
        if (p->keys[i1] < target) {
            lo = i1 + 1;
            if (lo < i2 && p->keys[i2] < target) {
                lo = i2 + 1;
            }
        } else {
            hi = i1;
            if (i0 < hi && p->keys[i0] >= target) {
                hi = i0;
            }
        }
    }

    const v128_t vtarget = wasm_i32x4_splat(target);
    uint32_t i = lo & ~3u;
    if (i > lo) i = lo;
    // Align scan in 4-key chunks starting from `lo`
    i = lo;
    for (; i + 4 <= hi; i += 4) {
        v128_t kv = wasm_v128_load(&p->keys[i]);
        // keys[j] >= target  <=>  !(target > keys[j])
        v128_t lt = wasm_i32x4_lt(kv, vtarget);
        uint32_t mask = static_cast<uint32_t>(wasm_i32x4_bitmask(lt));
        if (mask != 0xFu) {
            // At least one lane is >= target; find first zero bit in mask
            for (uint32_t lane = 0; lane < 4; ++lane) {
                if ((mask & (1u << lane)) == 0) {
                    return i + lane;
                }
            }
        }
    }
    for (; i < hi; ++i) {
        if (p->keys[i] >= target) return i;
    }
    return hi;
}

uint32_t page_contiguous_free(const BTreePage* p) {
    if (p->hdr.heap_top <= PAYLOAD_BASE) return 0;
    return static_cast<uint32_t>(p->hdr.heap_top - PAYLOAD_BASE);
}

uint32_t page_total_free(const BTreePage* p) {
    return page_contiguous_free(p) + p->hdr.fragmented;
}

void page_compact(BTreePage* p) {
    if (p->hdr.type != static_cast<uint8_t>(PageType::LEAF) || p->hdr.fragmented == 0) {
        return;
    }
    uint8_t scratch[PAGE_SIZE];
    uint16_t write_pos = PAGE_SIZE;
    const uint8_t* raw = reinterpret_cast<const uint8_t*>(p);

    for (uint16_t i = 0; i < p->hdr.count; ++i) {
        uint16_t len = p->slots[i].len;
        write_pos = static_cast<uint16_t>(write_pos - len);
        memcpy(scratch + write_pos, raw + p->slots[i].offset, len);
        p->slots[i].offset = write_pos;
    }
    uint16_t used = static_cast<uint16_t>(PAGE_SIZE - write_pos);
    memcpy(reinterpret_cast<uint8_t*>(p) + write_pos, scratch + write_pos, used);
    p->hdr.heap_top = write_pos;
    p->hdr.fragmented = 0;
    p->hdr.lsn += 1;
}

bool page_leaf_insert(BTreePage* p, int32_t key, const uint8_t* val, uint16_t len) {
    uint32_t idx = page_simd_lower_bound(p, key);
    if (idx < p->hdr.count && p->keys[idx] == key) {
        // In-place update if new value fits in old slot
        if (len <= p->slots[idx].len) {
            uint16_t diff = static_cast<uint16_t>(p->slots[idx].len - len);
            memcpy(reinterpret_cast<uint8_t*>(p) + p->slots[idx].offset, val, len);
            p->slots[idx].len = len;
            p->hdr.fragmented = static_cast<uint16_t>(p->hdr.fragmented + diff);
            p->hdr.lsn += 1;
            return true;
        }
        if (page_contiguous_free(p) < len) {
            if (page_total_free(p) < len) return false;
            page_compact(p);
        }
        p->hdr.fragmented = static_cast<uint16_t>(p->hdr.fragmented + p->slots[idx].len);
        p->hdr.heap_top = static_cast<uint16_t>(p->hdr.heap_top - len);
        memcpy(reinterpret_cast<uint8_t*>(p) + p->hdr.heap_top, val, len);
        p->slots[idx].offset = p->hdr.heap_top;
        p->slots[idx].len = len;
        p->hdr.lsn += 1;
        return true;
    }

    if (p->hdr.count >= MAX_PAGE_KEYS) return false;
    if (page_contiguous_free(p) < len) {
        if (page_total_free(p) < len) return false;
        page_compact(p);
    }

    // Shift keys & slots via bulk-memory memmove
    if (idx < p->hdr.count) {
        uint32_t tail = p->hdr.count - idx;
        memmove(&p->keys[idx + 1], &p->keys[idx], tail * sizeof(int32_t));
        memmove(&p->slots[idx + 1], &p->slots[idx], tail * sizeof(LeafSlot));
    }

    p->hdr.heap_top = static_cast<uint16_t>(p->hdr.heap_top - len);
    memcpy(reinterpret_cast<uint8_t*>(p) + p->hdr.heap_top, val, len);
    p->keys[idx] = key;
    p->slots[idx].offset = p->hdr.heap_top;
    p->slots[idx].len = len;
    p->hdr.count += 1;
    p->hdr.lsn += 1;
    return true;
}

bool page_leaf_delete(BTreePage* p, int32_t key) {
    uint32_t idx = page_simd_lower_bound(p, key);
    if (idx >= p->hdr.count || p->keys[idx] != key) {
        return false;
    }
    p->hdr.fragmented = static_cast<uint16_t>(p->hdr.fragmented + p->slots[idx].len);
    uint32_t tail = p->hdr.count - idx - 1;
    if (tail > 0) {
        memmove(&p->keys[idx], &p->keys[idx + 1], tail * sizeof(int32_t));
        memmove(&p->slots[idx], &p->slots[idx + 1], tail * sizeof(LeafSlot));
    }
    p->hdr.count -= 1;
    p->hdr.lsn += 1;
    return true;
}

bool page_interior_insert(BTreePage* p, int32_t sep_key, uint32_t left_child, uint32_t right_child) {
    if (p->hdr.count >= MAX_PAGE_KEYS) return false;
    uint32_t idx = page_simd_lower_bound(p, sep_key);
    uint32_t n = p->hdr.count;

    if (idx == n) {
        p->keys[n] = sep_key;
        p->children[n] = left_child;
        p->hdr.right_or_next = right_child;
    } else {
        uint32_t tail = n - idx;
        memmove(&p->keys[idx + 1], &p->keys[idx], tail * sizeof(int32_t));
        memmove(&p->children[idx + 1], &p->children[idx], tail * sizeof(uint32_t));
        p->keys[idx] = sep_key;
        p->children[idx] = left_child;
        if (idx + 1 < n + 1) {
            p->children[idx + 1] = right_child;
        }
    }
    p->hdr.count += 1;
    p->hdr.lsn += 1;
    return true;
}
