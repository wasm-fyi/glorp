#ifndef SQLITE_BTREE_PAGE_HPP
#define SQLITE_BTREE_PAGE_HPP

#include <stdint.h>
#include <stddef.h>
#include "varint.hpp"

constexpr uint32_t SQLITE_PAGE_SIZE = 4096u;
constexpr uint32_t OVERFLOW_DATA_BYTES = SQLITE_PAGE_SIZE - 4u;

constexpr uint8_t PAGE_TYPE_INTERIOR_TABLE = 0x05u;
constexpr uint8_t PAGE_TYPE_LEAF_TABLE     = 0x0Du;

/* SQLite3 leaf table payload spill limits for usable = 4096 */
constexpr uint32_t LEAF_MAX_LOCAL = SQLITE_PAGE_SIZE - 35u;
constexpr uint32_t LEAF_MIN_LOCAL = ((SQLITE_PAGE_SIZE - 12u) * 32u / 255u) - 23u;

static inline uint32_t compute_local_payload(uint32_t payload_size) {
    if (payload_size <= LEAF_MAX_LOCAL) {
        return payload_size;
    }
    uint32_t surplus = LEAF_MIN_LOCAL + (payload_size - LEAF_MIN_LOCAL) % OVERFLOW_DATA_BYTES;
    return (surplus <= LEAF_MAX_LOCAL) ? surplus : LEAF_MIN_LOCAL;
}

struct BTreePageHeader {
    static uint8_t type(const uint8_t *p) { return p[0]; }
    static void set_type(uint8_t *p, uint8_t t) { p[0] = t; }

    static uint16_t num_cells(const uint8_t *p) { return get_be16(p + 3); }
    static void set_num_cells(uint8_t *p, uint16_t n) { put_be16(p + 3, n); }

    static uint16_t content_offset(const uint8_t *p) {
        uint16_t v = get_be16(p + 5);
        return v == 0u ? (uint16_t)SQLITE_PAGE_SIZE : v;
    }
    static void set_content_offset(uint8_t *p, uint16_t off) {
        put_be16(p + 5, (off == SQLITE_PAGE_SIZE) ? 0u : off);
    }

    static uint8_t frag_bytes(const uint8_t *p) { return p[7]; }
    static void set_frag_bytes(uint8_t *p, uint8_t f) { p[7] = f; }

    static uint32_t right_child(const uint8_t *p) { return get_be32(p + 8); }
    static void set_right_child(uint8_t *p, uint32_t pg) { put_be32(p + 8, pg); }

    static uint32_t hdr_size(const uint8_t *p) {
        return (p[0] == PAGE_TYPE_INTERIOR_TABLE) ? 12u : 8u;
    }

    static uint16_t cell_ptr(const uint8_t *p, uint16_t idx) {
        return get_be16(p + hdr_size(p) + (uint32_t)idx * 2u);
    }
    static void set_cell_ptr(uint8_t *p, uint16_t idx, uint16_t off) {
        put_be16(p + hdr_size(p) + (uint32_t)idx * 2u, off);
    }

    static uint32_t ptr_array_end(const uint8_t *p) {
        return hdr_size(p) + (uint32_t)num_cells(p) * 2u;
    }

    static uint32_t contiguous_free(const uint8_t *p) {
        uint32_t end_ptrs = ptr_array_end(p);
        uint32_t content = content_offset(p);
        return (content > end_ptrs) ? (content - end_ptrs) : 0u;
    }
};

#endif /* SQLITE_BTREE_PAGE_HPP */
