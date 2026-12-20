#ifndef SQLITE_BTREE_HPP
#define SQLITE_BTREE_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "btree_page.hpp"

constexpr uint32_t MAX_BTREE_PAGES = 768u;
constexpr uint32_t INVALID_PGNO    = 0u;

struct BTreeStats {
    uint64_t inserts;
    uint64_t updates;
    uint64_t deletes;
    uint64_t lookups;
    uint64_t leaf_splits;
    uint64_t interior_splits;
    uint64_t overflow_pages_alloc;
    uint64_t overflow_pages_freed;
    uint64_t page_defrags;
    uint64_t binary_search_probes;
};

class SqliteBTree {
public:
    SqliteBTree();
    ~SqliteBTree();

    bool init();
    void destroy();

    bool insert_or_replace(uint64_t rowid, const uint8_t *payload, uint32_t payload_len);
    bool remove(uint64_t rowid);
    bool find(uint64_t rowid, uint8_t *out_buf, uint32_t buf_cap, uint32_t *out_len);

    template <typename Fn>
    uint32_t range_scan(uint64_t lo_rowid, uint64_t hi_rowid, uint8_t *scratch, uint32_t cap, Fn &&cb);

    uint32_t root_pgno() const { return root_pgno_; }
    uint32_t tree_depth() const { return depth_; }
    uint32_t active_pages() const { return next_pgno_ - 1u - free_count_; }
    const BTreeStats &stats() const { return stats_; }

    /* Exposed for range_scan template */
    const uint8_t *page_ptr(uint32_t pgno) const { return pages_ + ((size_t)pgno * SQLITE_PAGE_SIZE); }
    bool read_cell_payload(const uint8_t *cell, uint32_t *out_len, uint8_t *out_buf, uint32_t cap);

private:
    uint8_t *page_mut(uint32_t pgno) { return pages_ + ((size_t)pgno * SQLITE_PAGE_SIZE); }

    uint32_t alloc_page(uint8_t page_type);
    uint32_t alloc_raw_page();
    void     free_page(uint32_t pgno);

    void     free_overflow_chain(uint32_t first_ovf);
    uint32_t write_overflow_chain(const uint8_t *data, uint32_t len);
    bool     read_overflow_chain(uint32_t first_ovf, uint8_t *dst, uint32_t len);

    /* Binary search on cell pointer arrays */
    uint16_t leaf_search(const uint8_t *page, uint64_t rowid, bool *exact);
    uint16_t interior_search(const uint8_t *page, uint64_t rowid);

    uint32_t leaf_cell_size(const uint8_t *cell) const;
    uint32_t interior_cell_size(const uint8_t *cell) const;
    void     defragment_page(uint8_t *page);

    struct PathFrame {
        uint32_t pgno;
        uint16_t child_idx; /* index in cell array, or num_cells if right_child */
    };

    bool insert_encoded_cell(uint64_t rowid, const uint8_t *cell_bytes, uint32_t cell_len);
    bool insert_into_leaf(uint32_t leaf_pgno, uint64_t rowid, const uint8_t *cell_bytes, uint32_t cell_len,
                          PathFrame *path, uint32_t path_len);
    bool split_leaf_and_insert(uint32_t leaf_pgno, uint16_t ins_idx, const uint8_t *cell_bytes, uint32_t cell_len,
                               PathFrame *path, uint32_t path_len);
    bool insert_into_parent(PathFrame *path, uint32_t depth_idx,
                            uint32_t left_pgno, uint64_t sep_rowid, uint32_t right_pgno);

    uint8_t    *pages_;
    uint32_t   *free_stack_;
    uint32_t    free_count_;
    uint32_t    next_pgno_;
    uint32_t    root_pgno_;
    uint32_t    depth_;
    uint8_t    *scratch_page_;
    uint8_t    *cell_tmp_;
    BTreeStats  stats_;
};

template <typename Fn>
uint32_t SqliteBTree::range_scan(uint64_t lo_rowid, uint64_t hi_rowid, uint8_t *scratch, uint32_t cap, Fn &&cb) {
    /* Recursive in-order walk for exact key-ordered scan across leaf pages */
    struct Walker {
        SqliteBTree *tree;
        uint64_t lo;
        uint64_t hi;
        uint8_t *buf;
        uint32_t cap;
        Fn &cb;
        uint32_t count;

        void walk(uint32_t pgno) {
            const uint8_t *p = tree->page_ptr(pgno);
            uint16_t n = BTreePageHeader::num_cells(p);
            if (BTreePageHeader::type(p) == PAGE_TYPE_INTERIOR_TABLE) {
                uint16_t start = tree->interior_search(p, lo);
                for (uint16_t i = start; i < n; i++) {
                    const uint8_t *cell = p + BTreePageHeader::cell_ptr(p, i);
                    uint32_t child = get_be32(cell);
                    uint64_t sep = 0ULL;
                    get_varint64(cell + 4, &sep);
                    walk(child);
                    if (sep >= hi) return;
                }
                walk(BTreePageHeader::right_child(p));
            } else {
                bool exact = false;
                uint16_t start = tree->leaf_search(p, lo, &exact);
                for (uint16_t i = start; i < n; i++) {
                    const uint8_t *cell = p + BTreePageHeader::cell_ptr(p, i);
                    uint64_t plen = 0ULL, rk = 0ULL;
                    uint32_t off = get_varint64(cell, &plen);
                    get_varint64(cell + off, &rk);
                    if (rk > hi) return;
                    uint32_t got_len = 0u;
                    if (tree->read_cell_payload(cell, &got_len, buf, cap)) {
                        cb(rk, buf, got_len);
                        count++;
                    }
                }
            }
        }
    } w{this, lo_rowid, hi_rowid, scratch, cap, cb, 0u};

    if (root_pgno_ != INVALID_PGNO) {
        w.walk(root_pgno_);
    }
    return w.count;
}

#endif /* SQLITE_BTREE_HPP */
