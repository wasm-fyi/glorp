#pragma once
#include <stdint.h>
#include <stddef.h>

static constexpr uint32_t PAGE_SIZE = 4096;
static constexpr uint32_t INVALID_PAGE = 0xFFFFFFFFu;
// Max slots in a 4KB slotted page (aligned to 4 for simd128 key scan)
static constexpr uint32_t MAX_PAGE_KEYS = 160;

enum class PageType : uint8_t {
    FREE = 0,
    LEAF = 1,
    INTERIOR = 2,
};

struct SlottedHeader {
    uint32_t page_id;
    uint32_t lsn;
    uint32_t right_or_next; // interior: rightmost child; leaf: next leaf page
    uint32_t prev_leaf;     // leaf: previous leaf page
    uint16_t count;         // number of active entries
    uint16_t heap_top;      // downward-growing payload arena cursor
    uint8_t  type;          // PageType
    uint8_t  level;         // 0 = leaf, >0 = interior
    uint16_t fragmented;    // dead bytes inside payload arena
    uint64_t checksum;      // xxHash64 over page body
};

struct LeafSlot {
    uint16_t offset;
    uint16_t len;
};

// 4KB page layout:
// [0..32)        SlottedHeader (32 bytes)
// [32..672)      int32_t keys[160] (16-byte aligned for wasm_i32x4_load!)
// [672..1312)    LeafSlot slots[160] (for LEAF) OR uint32_t children[160] (for INTERIOR)
// [1312..4096)   Payload heap growing downward from 4096
struct alignas(16) BTreePage {
    SlottedHeader hdr;
    alignas(16) int32_t keys[MAX_PAGE_KEYS];
    union {
        LeafSlot slots[MAX_PAGE_KEYS];
        uint32_t children[MAX_PAGE_KEYS];
    };
    uint8_t payload[PAGE_SIZE - 32 - MAX_PAGE_KEYS * 4 - MAX_PAGE_KEYS * 4];
};

static_assert(sizeof(BTreePage) == PAGE_SIZE, "BTreePage must be exactly 4KB");
static constexpr uint16_t PAYLOAD_BASE = static_cast<uint16_t>(offsetof(BTreePage, payload));

void page_init(BTreePage* p, uint32_t page_id, PageType type, uint8_t level);
void page_update_checksum(BTreePage* p);
bool page_verify_checksum(const BTreePage* p);

// SIMD128 intra-page key lookup: returns first index i in [0, count) where keys[i] >= target
uint32_t page_simd_lower_bound(const BTreePage* p, int32_t target);

// Free contiguous payload space before compaction
uint32_t page_contiguous_free(const BTreePage* p);
// Total free space including fragmented dead bytes
uint32_t page_total_free(const BTreePage* p);

void page_compact(BTreePage* p);
bool page_leaf_insert(BTreePage* p, int32_t key, const uint8_t* val, uint16_t len);
bool page_leaf_delete(BTreePage* p, int32_t key);
bool page_interior_insert(BTreePage* p, int32_t sep_key, uint32_t left_child, uint32_t right_child);
