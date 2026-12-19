#pragma once

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"

namespace glorp_db {

static constexpr int8_t kCtrlEmpty    = static_cast<int8_t>(0x80); // -128
static constexpr int8_t kCtrlDeleted  = static_cast<int8_t>(0xFE); // -2
static constexpr int8_t kCtrlSentinel = static_cast<int8_t>(0xFF); // -1
static constexpr size_t kGroupWidth   = 16;

struct IndexValue {
    uint64_t row_id;
    uint32_t page_no;
    uint32_t tag;
};

struct alignas(16) KVSlot {
    uint64_t key;
    IndexValue val;
};

class SwissTable {
public:
    SwissTable() = default;

    void init(size_t initial_cap = 32) {
        size_t cap = 32;
        while (cap < initial_cap) cap <<= 1;
        allocate(cap);
    }

    bool insert_or_assign(uint64_t key, const IndexValue& val, bool* inserted_new = nullptr) {
        if (growth_left_ == 0) {
            rehash_or_grow();
        }

        const uint64_t h = hash_key(key);
        const int8_t h2 = static_cast<int8_t>(h & 0x7Fu);
        const size_t mask = cap_ - 1;
        size_t pos = static_cast<size_t>(h >> 7) & mask;
        size_t step = 0;

        const v128_t h2_vec = wasm_i8x16_splat(h2);
        const v128_t empty_vec = wasm_i8x16_splat(kCtrlEmpty);
        const v128_t avail_thresh = wasm_i8x16_splat(kCtrlSentinel); // < -1 => Empty (-128) or Deleted (-2)

        size_t first_avail = SIZE_MAX;

        for (;;) {
            const v128_t ctrl = wasm_v128_load(&ctrl_[pos]);
            uint32_t match_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, h2_vec)));
            while (match_mask != 0) {
                const uint32_t bit = static_cast<uint32_t>(__builtin_ctz(match_mask));
                const size_t idx = (pos + bit) & mask;
                if (slots_[idx].key == key) {
                    slots_[idx].val = val;
                    if (inserted_new) *inserted_new = false;
                    return true;
                }
                match_mask &= (match_mask - 1);
            }

            if (first_avail == SIZE_MAX) {
                const uint32_t avail_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_lt(ctrl, avail_thresh)));
                if (avail_mask != 0) {
                    const uint32_t bit = static_cast<uint32_t>(__builtin_ctz(avail_mask));
                    first_avail = (pos + bit) & mask;
                }
            }

            const uint32_t empty_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, empty_vec)));
            if (empty_mask != 0) {
                const size_t target = (first_avail != SIZE_MAX)
                    ? first_avail
                    : ((pos + static_cast<size_t>(__builtin_ctz(empty_mask))) & mask);
                if (ctrl_[target] == kCtrlEmpty) {
                    --growth_left_;
                } else {
                    --tombstones_;
                }
                set_ctrl(target, h2);
                slots_[target].key = key;
                slots_[target].val = val;
                ++size_;
                if (inserted_new) *inserted_new = true;
                return true;
            }

            step += kGroupWidth;
            pos = (pos + step) & mask;
        }
    }

    const IndexValue* find(uint64_t key) const {
        const uint64_t h = hash_key(key);
        const int8_t h2 = static_cast<int8_t>(h & 0x7Fu);
        const size_t mask = cap_ - 1;
        size_t pos = static_cast<size_t>(h >> 7) & mask;
        size_t step = 0;

        const v128_t h2_vec = wasm_i8x16_splat(h2);
        const v128_t empty_vec = wasm_i8x16_splat(kCtrlEmpty);

        for (;;) {
            const v128_t ctrl = wasm_v128_load(&ctrl_[pos]);
            uint32_t match_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, h2_vec)));
            while (match_mask != 0) {
                const uint32_t bit = static_cast<uint32_t>(__builtin_ctz(match_mask));
                const size_t idx = (pos + bit) & mask;
                if (slots_[idx].key == key) {
                    return &slots_[idx].val;
                }
                match_mask &= (match_mask - 1);
            }

            if (wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, empty_vec)) != 0) {
                return nullptr;
            }

            step += kGroupWidth;
            pos = (pos + step) & mask;
        }
    }

    bool erase(uint64_t key) {
        const uint64_t h = hash_key(key);
        const int8_t h2 = static_cast<int8_t>(h & 0x7Fu);
        const size_t mask = cap_ - 1;
        size_t pos = static_cast<size_t>(h >> 7) & mask;
        size_t step = 0;

        const v128_t h2_vec = wasm_i8x16_splat(h2);
        const v128_t empty_vec = wasm_i8x16_splat(kCtrlEmpty);

        for (;;) {
            const v128_t ctrl = wasm_v128_load(&ctrl_[pos]);
            uint32_t match_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, h2_vec)));
            while (match_mask != 0) {
                const uint32_t bit = static_cast<uint32_t>(__builtin_ctz(match_mask));
                const size_t idx = (pos + bit) & mask;
                if (slots_[idx].key == key) {
                    // Check if current group has any kCtrlEmpty; if so, slot can become kCtrlEmpty
                    // only if we knew probe sequences didn't pass through it. SwissTable simply marks kCtrlDeleted
                    // unless the entire group had an empty slot before wrap, which is tricky across wrap.
                    set_ctrl(idx, kCtrlDeleted);
                    --size_;
                    ++tombstones_;
                    return true;
                }
                match_mask &= (match_mask - 1);
            }

            if (wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, empty_vec)) != 0) {
                return false;
            }

            step += kGroupWidth;
            pos = (pos + step) & mask;
        }
    }

    size_t size() const { return size_; }
    size_t capacity() const { return cap_; }

    uint64_t digest_entries() const {
        uint64_t acc_xor = 0;
        uint64_t acc_sum = 0;
        const v128_t zero_vec = wasm_i8x16_splat(0);
        for (size_t base = 0; base < cap_; base += kGroupWidth) {
            const v128_t ctrl = wasm_v128_load(&ctrl_[base]);
            // Full slots have top bit 0 (ctrl >= 0)
            uint32_t full_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_ge(ctrl, zero_vec)));
            while (full_mask != 0) {
                const uint32_t bit = static_cast<uint32_t>(__builtin_ctz(full_mask));
                const KVSlot& s = slots_[base + bit];
                uint64_t mix = s.key ^ (s.val.row_id * 0x9E3779B97F4A7C15ULL) ^
                               (static_cast<uint64_t>(s.val.page_no) << 32) ^ s.val.tag;
                mix = (mix ^ (mix >> 30)) * 0xBF58476D1CE4E5B9ULL;
                acc_xor ^= mix;
                acc_sum += mix;
                full_mask &= (full_mask - 1);
            }
        }
        return glorp_fnv1a64_u64(glorp_fnv1a64_u64(glorp_fnv1a64_init(), acc_xor), acc_sum);
    }

private:
    static inline uint64_t hash_key(uint64_t key) {
        return XXH64(&key, sizeof(key), 0x517cc1b727220a95ULL);
    }

    static size_t max_load(size_t cap) {
        return (cap * 7) / 8; // 87.5% load factor
    }

    void set_ctrl(size_t idx, int8_t c) {
        ctrl_[idx] = c;
        // Mirror first kGroupWidth - 1 bytes at ctrl_[cap_ .. cap_ + kGroupWidth - 2]
        // plus kCtrlSentinel at ctrl_[cap_ - 1] wrap boundary.
        if (idx < kGroupWidth - 1) {
            ctrl_[cap_ + idx] = c;
        }
    }

    void allocate(size_t cap) {
        cap_ = cap;
        size_ = 0;
        tombstones_ = 0;
        growth_left_ = max_load(cap);

        // Allocate 16-byte aligned ctrl + slots using glorp_malloc
        const size_t ctrl_bytes = cap + kGroupWidth;
        raw_ctrl_ = static_cast<uint8_t*>(glorp_malloc(ctrl_bytes + 16));
        const uintptr_t aligned_addr = (reinterpret_cast<uintptr_t>(raw_ctrl_) + 15u) & ~uintptr_t(15);
        ctrl_ = reinterpret_cast<int8_t*>(aligned_addr);
        memset(ctrl_, static_cast<uint8_t>(kCtrlEmpty), ctrl_bytes);
        ctrl_[cap_] = kCtrlSentinel;

        raw_slots_ = static_cast<uint8_t*>(glorp_malloc(cap * sizeof(KVSlot) + 16));
        const uintptr_t aligned_slots = (reinterpret_cast<uintptr_t>(raw_slots_) + 15u) & ~uintptr_t(15);
        slots_ = reinterpret_cast<KVSlot*>(aligned_slots);
    }

    void rehash_or_grow() {
        // If tombstones account for significant lost capacity, rehash in place without growing
        const size_t new_cap = (size_ * 2 <= max_load(cap_)) ? cap_ : (cap_ * 2);
        const int8_t* old_ctrl = ctrl_;
        const KVSlot* old_slots = slots_;
        const size_t old_cap = cap_;

        allocate(new_cap);

        for (size_t i = 0; i < old_cap; ++i) {
            if (old_ctrl[i] >= 0) {
                insert_fresh(old_slots[i].key, old_slots[i].val);
            }
        }
    }

    void insert_fresh(uint64_t key, const IndexValue& val) {
        const uint64_t h = hash_key(key);
        const int8_t h2 = static_cast<int8_t>(h & 0x7Fu);
        const size_t mask = cap_ - 1;
        size_t pos = static_cast<size_t>(h >> 7) & mask;
        size_t step = 0;
        const v128_t empty_vec = wasm_i8x16_splat(kCtrlEmpty);

        for (;;) {
            const v128_t ctrl = wasm_v128_load(&ctrl_[pos]);
            const uint32_t empty_mask = static_cast<uint32_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(ctrl, empty_vec)));
            if (empty_mask != 0) {
                const size_t idx = (pos + static_cast<size_t>(__builtin_ctz(empty_mask))) & mask;
                set_ctrl(idx, h2);
                slots_[idx].key = key;
                slots_[idx].val = val;
                ++size_;
                --growth_left_;
                return;
            }
            step += kGroupWidth;
            pos = (pos + step) & mask;
        }
    }

    int8_t* ctrl_ = nullptr;
    KVSlot* slots_ = nullptr;
    uint8_t* raw_ctrl_ = nullptr;
    uint8_t* raw_slots_ = nullptr;
    size_t cap_ = 0;
    size_t size_ = 0;
    size_t tombstones_ = 0;
    size_t growth_left_ = 0;
};

} // namespace glorp_db
