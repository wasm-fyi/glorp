#include "btree.hpp"
#include "glorp_shim.h"

SqliteBTree::SqliteBTree()
    : pages_(nullptr), free_stack_(nullptr), free_count_(0),
      next_pgno_(1), root_pgno_(INVALID_PGNO), depth_(0),
      scratch_page_(nullptr), cell_tmp_(nullptr), stats_{} {}

SqliteBTree::~SqliteBTree() {
    destroy();
}

bool SqliteBTree::init() {
    destroy();
    pages_ = (uint8_t *)glorp_calloc(MAX_BTREE_PAGES, SQLITE_PAGE_SIZE);
    free_stack_ = (uint32_t *)glorp_calloc(MAX_BTREE_PAGES, sizeof(uint32_t));
    scratch_page_ = (uint8_t *)glorp_malloc(SQLITE_PAGE_SIZE);
    cell_tmp_ = (uint8_t *)glorp_malloc(SQLITE_PAGE_SIZE);
    if (!pages_ || !free_stack_ || !scratch_page_ || !cell_tmp_) return false;

    free_count_ = 0u;
    next_pgno_ = 1u; /* pgno 0 is reserved as INVALID_PGNO */
    stats_ = BTreeStats{};
    root_pgno_ = alloc_page(PAGE_TYPE_LEAF_TABLE);
    if (root_pgno_ == INVALID_PGNO) return false;
    depth_ = 1u;
    return true;
}

void SqliteBTree::destroy() {
    if (pages_) glorp_free(pages_);
    if (free_stack_) glorp_free(free_stack_);
    if (scratch_page_) glorp_free(scratch_page_);
    if (cell_tmp_) glorp_free(cell_tmp_);
    pages_ = nullptr;
    free_stack_ = nullptr;
    scratch_page_ = nullptr;
    cell_tmp_ = nullptr;
}

uint32_t SqliteBTree::alloc_raw_page() {
    if (free_count_ > 0u) {
        uint32_t pg = free_stack_[--free_count_];
        uint8_t *p = page_mut(pg);
        for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) p[i] = 0u;
        return pg;
    }
    if (next_pgno_ >= MAX_BTREE_PAGES) return INVALID_PGNO;
    uint32_t pg = next_pgno_++;
    uint8_t *p = page_mut(pg);
    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) p[i] = 0u;
    return pg;
}

uint32_t SqliteBTree::alloc_page(uint8_t page_type) {
    uint32_t pg = alloc_raw_page();
    if (pg == INVALID_PGNO) return INVALID_PGNO;
    uint8_t *p = page_mut(pg);
    BTreePageHeader::set_type(p, page_type);
    BTreePageHeader::set_num_cells(p, 0u);
    BTreePageHeader::set_content_offset(p, SQLITE_PAGE_SIZE);
    BTreePageHeader::set_frag_bytes(p, 0u);
    if (page_type == PAGE_TYPE_INTERIOR_TABLE) {
        BTreePageHeader::set_right_child(p, INVALID_PGNO);
    }
    return pg;
}

void SqliteBTree::free_page(uint32_t pgno) {
    if (pgno == INVALID_PGNO || free_count_ >= MAX_BTREE_PAGES) return;
    free_stack_[free_count_++] = pgno;
}

void SqliteBTree::free_overflow_chain(uint32_t first_ovf) {
    uint32_t cur = first_ovf;
    while (cur != INVALID_PGNO) {
        uint32_t nxt = get_be32(page_ptr(cur));
        free_page(cur);
        stats_.overflow_pages_freed++;
        cur = nxt;
    }
}

uint32_t SqliteBTree::write_overflow_chain(const uint8_t *data, uint32_t len) {
    uint32_t first = INVALID_PGNO;
    uint32_t prev = INVALID_PGNO;
    uint32_t pos = 0u;

    while (pos < len) {
        uint32_t ovf = alloc_raw_page();
        if (ovf == INVALID_PGNO) {
            free_overflow_chain(first);
            return INVALID_PGNO;
        }
        stats_.overflow_pages_alloc++;
        if (first == INVALID_PGNO) first = ovf;
        if (prev != INVALID_PGNO) {
            put_be32(page_mut(prev), ovf);
        }
        uint8_t *p = page_mut(ovf);
        put_be32(p, INVALID_PGNO);
        uint32_t chunk = len - pos;
        if (chunk > OVERFLOW_DATA_BYTES) chunk = OVERFLOW_DATA_BYTES;
        for (uint32_t i = 0u; i < chunk; i++) {
            p[4u + i] = data[pos + i];
        }
        pos += chunk;
        prev = ovf;
    }
    return first;
}

bool SqliteBTree::read_overflow_chain(uint32_t first_ovf, uint8_t *dst, uint32_t len) {
    uint32_t cur = first_ovf;
    uint32_t pos = 0u;
    while (pos < len) {
        if (cur == INVALID_PGNO) return false;
        const uint8_t *p = page_ptr(cur);
        uint32_t nxt = get_be32(p);
        uint32_t chunk = len - pos;
        if (chunk > OVERFLOW_DATA_BYTES) chunk = OVERFLOW_DATA_BYTES;
        for (uint32_t i = 0u; i < chunk; i++) {
            dst[pos + i] = p[4u + i];
        }
        pos += chunk;
        cur = nxt;
    }
    return true;
}

uint16_t SqliteBTree::leaf_search(const uint8_t *page, uint64_t rowid, bool *exact) {
    uint16_t lo = 0u;
    uint16_t hi = BTreePageHeader::num_cells(page);
    *exact = false;

    while (lo < hi) {
        uint16_t mid = (uint16_t)(lo + ((hi - lo) >> 1));
        const uint8_t *cell = page + BTreePageHeader::cell_ptr(page, mid);
        uint64_t plen = 0ULL, key = 0ULL;
        uint32_t off = get_varint64(cell, &plen);
        get_varint64(cell + off, &key);
        stats_.binary_search_probes++;

        if (key == rowid) {
            *exact = true;
            return mid;
        } else if (key < rowid) {
            lo = (uint16_t)(mid + 1u);
        } else {
            hi = mid;
        }
    }
    return lo;
}

uint16_t SqliteBTree::interior_search(const uint8_t *page, uint64_t rowid) {
    uint16_t lo = 0u;
    uint16_t hi = BTreePageHeader::num_cells(page);

    while (lo < hi) {
        uint16_t mid = (uint16_t)(lo + ((hi - lo) >> 1));
        const uint8_t *cell = page + BTreePageHeader::cell_ptr(page, mid);
        uint64_t key = 0ULL;
        get_varint64(cell + 4, &key);
        stats_.binary_search_probes++;

        if (rowid <= key) {
            hi = mid;
        } else {
            lo = (uint16_t)(mid + 1u);
        }
    }
    return lo;
}

uint32_t SqliteBTree::leaf_cell_size(const uint8_t *cell) const {
    uint64_t plen = 0ULL, rowid = 0ULL;
    uint32_t v1 = get_varint64(cell, &plen);
    uint32_t v2 = get_varint64(cell + v1, &rowid);
    uint32_t local = compute_local_payload((uint32_t)plen);
    uint32_t ovf_bytes = (local < plen) ? 4u : 0u;
    return v1 + v2 + local + ovf_bytes;
}

uint32_t SqliteBTree::interior_cell_size(const uint8_t *cell) const {
    uint64_t key = 0ULL;
    uint32_t v = get_varint64(cell + 4, &key);
    return 4u + v;
}

void SqliteBTree::defragment_page(uint8_t *page) {
    uint16_t n = BTreePageHeader::num_cells(page);
    uint8_t ptype = BTreePageHeader::type(page);
    uint32_t hdr = BTreePageHeader::hdr_size(page);

    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) scratch_page_[i] = 0u;
    for (uint32_t i = 0u; i < hdr; i++) scratch_page_[i] = page[i];

    uint16_t write_pos = (uint16_t)SQLITE_PAGE_SIZE;
    for (uint16_t i = 0u; i < n; i++) {
        uint16_t off = BTreePageHeader::cell_ptr(page, i);
        const uint8_t *cell = page + off;
        uint32_t csize = (ptype == PAGE_TYPE_LEAF_TABLE)
            ? leaf_cell_size(cell)
            : interior_cell_size(cell);
        write_pos = (uint16_t)(write_pos - csize);
        for (uint32_t k = 0u; k < csize; k++) {
            scratch_page_[write_pos + k] = cell[k];
        }
        BTreePageHeader::set_cell_ptr(scratch_page_, i, write_pos);
    }

    BTreePageHeader::set_content_offset(scratch_page_, write_pos);
    BTreePageHeader::set_frag_bytes(scratch_page_, 0u);
    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) page[i] = scratch_page_[i];
    stats_.page_defrags++;
}

bool SqliteBTree::read_cell_payload(const uint8_t *cell, uint32_t *out_len, uint8_t *out_buf, uint32_t cap) {
    uint64_t plen = 0ULL, rk = 0ULL;
    uint32_t v1 = get_varint64(cell, &plen);
    uint32_t v2 = get_varint64(cell + v1, &rk);
    uint32_t total = (uint32_t)plen;
    if (total > cap) return false;

    uint32_t local = compute_local_payload(total);
    const uint8_t *src = cell + v1 + v2;
    for (uint32_t i = 0u; i < local; i++) {
        out_buf[i] = src[i];
    }
    if (local < total) {
        uint32_t first_ovf = get_be32(src + local);
        if (!read_overflow_chain(first_ovf, out_buf + local, total - local)) {
            return false;
        }
    }
    *out_len = total;
    return true;
}

bool SqliteBTree::find(uint64_t rowid, uint8_t *out_buf, uint32_t buf_cap, uint32_t *out_len) {
    stats_.lookups++;
    uint32_t cur = root_pgno_;
    while (cur != INVALID_PGNO) {
        const uint8_t *p = page_ptr(cur);
        if (BTreePageHeader::type(p) == PAGE_TYPE_INTERIOR_TABLE) {
            uint16_t idx = interior_search(p, rowid);
            uint16_t n = BTreePageHeader::num_cells(p);
            if (idx < n) {
                cur = get_be32(p + BTreePageHeader::cell_ptr(p, idx));
            } else {
                cur = BTreePageHeader::right_child(p);
            }
        } else {
            bool exact = false;
            uint16_t idx = leaf_search(p, rowid, &exact);
            if (!exact) return false;
            const uint8_t *cell = p + BTreePageHeader::cell_ptr(p, idx);
            return read_cell_payload(cell, out_len, out_buf, buf_cap);
        }
    }
    return false;
}

bool SqliteBTree::remove(uint64_t rowid) {
    uint32_t cur = root_pgno_;
    while (cur != INVALID_PGNO) {
        uint8_t *p = page_mut(cur);
        if (BTreePageHeader::type(p) == PAGE_TYPE_INTERIOR_TABLE) {
            uint16_t idx = interior_search(p, rowid);
            uint16_t n = BTreePageHeader::num_cells(p);
            cur = (idx < n)
                ? get_be32(p + BTreePageHeader::cell_ptr(p, idx))
                : BTreePageHeader::right_child(p);
        } else {
            bool exact = false;
            uint16_t idx = leaf_search(p, rowid, &exact);
            if (!exact) return false;

            uint16_t off = BTreePageHeader::cell_ptr(p, idx);
            const uint8_t *cell = p + off;
            uint64_t plen = 0ULL, rk = 0ULL;
            uint32_t v1 = get_varint64(cell, &plen);
            uint32_t v2 = get_varint64(cell + v1, &rk);
            uint32_t local = compute_local_payload((uint32_t)plen);
            if (local < plen) {
                free_overflow_chain(get_be32(cell + v1 + v2 + local));
            }

            uint32_t csize = v1 + v2 + local + ((local < plen) ? 4u : 0u);
            uint16_t n = BTreePageHeader::num_cells(p);
            for (uint16_t i = idx; i + 1u < n; i++) {
                BTreePageHeader::set_cell_ptr(p, i, BTreePageHeader::cell_ptr(p, (uint16_t)(i + 1u)));
            }
            BTreePageHeader::set_num_cells(p, (uint16_t)(n - 1u));

            uint32_t new_frag = (uint32_t)BTreePageHeader::frag_bytes(p) + csize;
            if (new_frag > 200u) {
                defragment_page(p);
            } else {
                BTreePageHeader::set_frag_bytes(p, (uint8_t)new_frag);
            }
            stats_.deletes++;
            return true;
        }
    }
    return false;
}

bool SqliteBTree::insert_encoded_cell(uint64_t rowid, const uint8_t *cell_bytes, uint32_t cell_len) {
    PathFrame path[16];
    uint32_t path_len = 0u;
    uint32_t cur = root_pgno_;

    while (true) {
        const uint8_t *p = page_ptr(cur);
        if (BTreePageHeader::type(p) == PAGE_TYPE_INTERIOR_TABLE) {
            uint16_t idx = interior_search(p, rowid);
            uint16_t n = BTreePageHeader::num_cells(p);
            path[path_len++] = PathFrame{cur, idx};
            cur = (idx < n)
                ? get_be32(p + BTreePageHeader::cell_ptr(p, idx))
                : BTreePageHeader::right_child(p);
        } else {
            break;
        }
    }

    return insert_into_leaf(cur, rowid, cell_bytes, cell_len, path, path_len);
}

bool SqliteBTree::insert_or_replace(uint64_t rowid, const uint8_t *payload, uint32_t payload_len) {
    /* Encode leaf cell into cell_tmp_ */
    uint32_t pos = 0u;
    pos += put_varint64(cell_tmp_ + pos, (uint64_t)payload_len);
    pos += put_varint64(cell_tmp_ + pos, rowid);
    uint32_t local = compute_local_payload(payload_len);
    for (uint32_t i = 0u; i < local; i++) {
        cell_tmp_[pos + i] = payload[i];
    }
    pos += local;
    if (local < payload_len) {
        uint32_t ovf = write_overflow_chain(payload + local, payload_len - local);
        if (ovf == INVALID_PGNO) return false;
        put_be32(cell_tmp_ + pos, ovf);
        pos += 4u;
    }

    return insert_encoded_cell(rowid, cell_tmp_, pos);
}

bool SqliteBTree::insert_into_leaf(uint32_t leaf_pgno, uint64_t rowid,
                                   const uint8_t *cell_bytes, uint32_t cell_len,
                                   PathFrame *path, uint32_t path_len) {
    uint8_t *p = page_mut(leaf_pgno);
    bool exact = false;
    uint16_t ins_idx = leaf_search(p, rowid, &exact);

    if (exact) {
        /* Replace existing row: free old overflow chain and remove old slot first */
        uint16_t old_off = BTreePageHeader::cell_ptr(p, ins_idx);
        const uint8_t *old_cell = p + old_off;
        uint64_t old_plen = 0ULL, old_rk = 0ULL;
        uint32_t v1 = get_varint64(old_cell, &old_plen);
        uint32_t v2 = get_varint64(old_cell + v1, &old_rk);
        uint32_t old_local = compute_local_payload((uint32_t)old_plen);
        if (old_local < old_plen) {
            free_overflow_chain(get_be32(old_cell + v1 + v2 + old_local));
        }
        uint32_t old_size = v1 + v2 + old_local + ((old_local < old_plen) ? 4u : 0u);
        uint16_t n = BTreePageHeader::num_cells(p);
        for (uint16_t i = ins_idx; i + 1u < n; i++) {
            BTreePageHeader::set_cell_ptr(p, i, BTreePageHeader::cell_ptr(p, (uint16_t)(i + 1u)));
        }
        BTreePageHeader::set_num_cells(p, (uint16_t)(n - 1u));
        uint32_t nf = (uint32_t)BTreePageHeader::frag_bytes(p) + old_size;
        if (nf > 200u) defragment_page(p);
        else BTreePageHeader::set_frag_bytes(p, (uint8_t)nf);
        stats_.updates++;
    } else {
        stats_.inserts++;
    }

    uint32_t needed = cell_len + 2u;
    if (BTreePageHeader::contiguous_free(p) < needed) {
        if (BTreePageHeader::frag_bytes(p) > 0u) {
            defragment_page(p);
        }
    }

    if (BTreePageHeader::contiguous_free(p) >= needed) {
        uint16_t n = BTreePageHeader::num_cells(p);
        uint16_t new_off = (uint16_t)(BTreePageHeader::content_offset(p) - cell_len);
        for (uint32_t i = 0u; i < cell_len; i++) {
            p[new_off + i] = cell_bytes[i];
        }
        for (uint16_t i = n; i > ins_idx; i--) {
            BTreePageHeader::set_cell_ptr(p, i, BTreePageHeader::cell_ptr(p, (uint16_t)(i - 1u)));
        }
        BTreePageHeader::set_cell_ptr(p, ins_idx, new_off);
        BTreePageHeader::set_num_cells(p, (uint16_t)(n + 1u));
        BTreePageHeader::set_content_offset(p, new_off);
        return true;
    }

    return split_leaf_and_insert(leaf_pgno, ins_idx, cell_bytes, cell_len, path, path_len);
}

bool SqliteBTree::split_leaf_and_insert(uint32_t leaf_pgno, uint16_t ins_idx,
                                        const uint8_t *cell_bytes, uint32_t cell_len,
                                        PathFrame *path, uint32_t path_len) {
    uint8_t *left = page_mut(leaf_pgno);
    uint16_t old_n = BTreePageHeader::num_cells(left);
    uint16_t total_n = (uint16_t)(old_n + 1u);

    /* Copy old page into scratch_page_ so we can rebuild left & right cleanly */
    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) scratch_page_[i] = left[i];

    uint32_t right_pgno = alloc_page(PAGE_TYPE_LEAF_TABLE);
    if (right_pgno == INVALID_PGNO) return false;
    uint8_t *right = page_mut(right_pgno);
    stats_.leaf_splits++;

    /* Find balanced split point k in [1 .. total_n-1] where BOTH sides fit in 4088 bytes */
    const uint32_t MAX_LEAF_BYTES = SQLITE_PAGE_SIZE - 8u;
    uint32_t cell_sizes[512];
    uint32_t total_bytes = 0u;
    for (uint16_t i = 0u; i < total_n; i++) {
        uint32_t sz = 0u;
        if (i == ins_idx) {
            sz = cell_len;
        } else {
            uint16_t src_i = (i < ins_idx) ? i : (uint16_t)(i - 1u);
            sz = leaf_cell_size(scratch_page_ + BTreePageHeader::cell_ptr(scratch_page_, src_i));
        }
        cell_sizes[i] = sz;
        total_bytes += sz + 2u;
    }

    uint16_t split_k = 0u;
    uint32_t best_diff = 0xFFFFFFFFu;
    uint32_t acc = 0u;
    for (uint16_t i = 0u; i + 1u < total_n; i++) {
        acc += cell_sizes[i] + 2u;
        uint32_t right_bytes = total_bytes - acc;
        if (acc <= MAX_LEAF_BYTES && right_bytes <= MAX_LEAF_BYTES) {
            uint32_t diff = (acc > right_bytes) ? (acc - right_bytes) : (right_bytes - acc);
            if (diff < best_diff) {
                best_diff = diff;
                split_k = (uint16_t)(i + 1u);
            }
        }
    }

    if (split_k == 0u) {
        /* Rare 3-way case: huge newly inserted cell sits between two halves that only fit separately.
           Split into left=[0..ins_idx), right=[ins_idx], and re-insert [ins_idx+1..total_n). */
        uint8_t *tail_buf = (uint8_t *)glorp_malloc(SQLITE_PAGE_SIZE);
        if (!tail_buf) {
            free_page(right_pgno);
            return false;
        }
        for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) tail_buf[i] = scratch_page_[i];

        for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) left[i] = 0u;
        BTreePageHeader::set_type(left, PAGE_TYPE_LEAF_TABLE);
        BTreePageHeader::set_content_offset(left, SQLITE_PAGE_SIZE);

        uint64_t sep_rowid = 0ULL;
        uint16_t l_content = (uint16_t)SQLITE_PAGE_SIZE;
        for (uint16_t i = 0u; i < ins_idx; i++) {
            const uint8_t *src = tail_buf + BTreePageHeader::cell_ptr(tail_buf, i);
            uint32_t sz = cell_sizes[i];
            l_content = (uint16_t)(l_content - sz);
            for (uint32_t b = 0u; b < sz; b++) left[l_content + b] = src[b];
            BTreePageHeader::set_cell_ptr(left, i, l_content);
            if (i + 1u == ins_idx) {
                uint64_t plen = 0ULL;
                uint32_t v1 = get_varint64(src, &plen);
                get_varint64(src + v1, &sep_rowid);
            }
        }
        BTreePageHeader::set_num_cells(left, ins_idx);
        BTreePageHeader::set_content_offset(left, l_content);

        uint16_t r_content = (uint16_t)(SQLITE_PAGE_SIZE - cell_len);
        for (uint32_t b = 0u; b < cell_len; b++) right[r_content + b] = cell_bytes[b];
        BTreePageHeader::set_cell_ptr(right, 0u, r_content);
        BTreePageHeader::set_num_cells(right, 1u);
        BTreePageHeader::set_content_offset(right, r_content);

        if (!insert_into_parent(path, path_len, leaf_pgno, sep_rowid, right_pgno)) {
            glorp_free(tail_buf);
            return false;
        }

        for (uint16_t g = (uint16_t)(ins_idx + 1u); g < total_n; g++) {
            const uint8_t *src = tail_buf + BTreePageHeader::cell_ptr(tail_buf, (uint16_t)(g - 1u));
            uint32_t sz = cell_sizes[g];
            uint64_t plen = 0ULL, rk = 0ULL;
            uint32_t v1 = get_varint64(src, &plen);
            get_varint64(src + v1, &rk);
            if (!insert_encoded_cell(rk, src, sz)) {
                glorp_free(tail_buf);
                return false;
            }
        }
        glorp_free(tail_buf);
        return true;
    }

    /* Reset left page and populate [0 .. split_k), tracking max rowid on left */
    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) left[i] = 0u;
    BTreePageHeader::set_type(left, PAGE_TYPE_LEAF_TABLE);
    BTreePageHeader::set_content_offset(left, SQLITE_PAGE_SIZE);

    uint64_t sep_rowid = 0ULL;
    uint16_t l_content = (uint16_t)SQLITE_PAGE_SIZE;
    for (uint16_t i = 0u; i < split_k; i++) {
        const uint8_t *src = (i == ins_idx)
            ? cell_bytes
            : (scratch_page_ + BTreePageHeader::cell_ptr(scratch_page_, (i < ins_idx) ? i : (uint16_t)(i - 1u)));
        uint32_t sz = cell_sizes[i];
        l_content = (uint16_t)(l_content - sz);
        for (uint32_t b = 0u; b < sz; b++) left[l_content + b] = src[b];
        BTreePageHeader::set_cell_ptr(left, i, l_content);
        if (i + 1u == split_k) {
            uint64_t plen = 0ULL;
            uint32_t v1 = get_varint64(src, &plen);
            get_varint64(src + v1, &sep_rowid);
        }
    }
    BTreePageHeader::set_num_cells(left, split_k);
    BTreePageHeader::set_content_offset(left, l_content);

    /* Populate right page with [split_k .. total_n) */
    uint16_t r_count = (uint16_t)(total_n - split_k);
    uint16_t r_content = (uint16_t)SQLITE_PAGE_SIZE;
    for (uint16_t i = 0u; i < r_count; i++) {
        uint16_t g = (uint16_t)(split_k + i);
        const uint8_t *src = (g == ins_idx)
            ? cell_bytes
            : (scratch_page_ + BTreePageHeader::cell_ptr(scratch_page_, (g < ins_idx) ? g : (uint16_t)(g - 1u)));
        uint32_t sz = cell_sizes[g];
        r_content = (uint16_t)(r_content - sz);
        for (uint32_t b = 0u; b < sz; b++) right[r_content + b] = src[b];
        BTreePageHeader::set_cell_ptr(right, i, r_content);
    }
    BTreePageHeader::set_num_cells(right, r_count);
    BTreePageHeader::set_content_offset(right, r_content);

    return insert_into_parent(path, path_len, leaf_pgno, sep_rowid, right_pgno);
}

bool SqliteBTree::insert_into_parent(PathFrame *path, uint32_t path_len,
                                     uint32_t left_pgno, uint64_t sep_rowid, uint32_t right_pgno) {
    if (path_len == 0u) {
        /* Root split: allocate new interior root pointing to (left_pgno, sep_rowid) and right_pgno */
        uint32_t new_root = alloc_page(PAGE_TYPE_INTERIOR_TABLE);
        if (new_root == INVALID_PGNO) return false;
        uint8_t *rp = page_mut(new_root);

        uint8_t cell[16];
        put_be32(cell, left_pgno);
        uint32_t clen = 4u + put_varint64(cell + 4, sep_rowid);

        uint16_t off = (uint16_t)(SQLITE_PAGE_SIZE - clen);
        for (uint32_t i = 0u; i < clen; i++) rp[off + i] = cell[i];
        BTreePageHeader::set_cell_ptr(rp, 0u, off);
        BTreePageHeader::set_num_cells(rp, 1u);
        BTreePageHeader::set_content_offset(rp, off);
        BTreePageHeader::set_right_child(rp, right_pgno);

        root_pgno_ = new_root;
        depth_++;
        return true;
    }

    PathFrame frame = path[path_len - 1u];
    uint8_t *parent = page_mut(frame.pgno);
    uint16_t n = BTreePageHeader::num_cells(parent);
    uint16_t ins_idx = frame.child_idx;

    /* Update existing child pointer (at ins_idx or right_child) to right_pgno,
       and insert new cell (left_pgno, sep_rowid) at ins_idx */
    uint8_t new_cell[16];
    put_be32(new_cell, left_pgno);
    uint32_t clen = 4u + put_varint64(new_cell + 4, sep_rowid);

    if (BTreePageHeader::contiguous_free(parent) < clen + 2u && BTreePageHeader::frag_bytes(parent) > 0u) {
        defragment_page(parent);
    }

    if (BTreePageHeader::contiguous_free(parent) >= clen + 2u) {
        if (ins_idx < n) {
            put_be32(parent + BTreePageHeader::cell_ptr(parent, ins_idx), right_pgno);
        } else {
            BTreePageHeader::set_right_child(parent, right_pgno);
        }
        uint16_t off = (uint16_t)(BTreePageHeader::content_offset(parent) - clen);
        for (uint32_t i = 0u; i < clen; i++) parent[off + i] = new_cell[i];
        for (uint16_t i = n; i > ins_idx; i--) {
            BTreePageHeader::set_cell_ptr(parent, i, BTreePageHeader::cell_ptr(parent, (uint16_t)(i - 1u)));
        }
        BTreePageHeader::set_cell_ptr(parent, ins_idx, off);
        BTreePageHeader::set_num_cells(parent, (uint16_t)(n + 1u));
        BTreePageHeader::set_content_offset(parent, off);
        return true;
    }

    /* Interior page split */
    stats_.interior_splits++;
    struct Entry {
        uint32_t child;
        uint64_t key;
    };
    Entry entries[512];
    uint16_t total_n = (uint16_t)(n + 1u);
    uint32_t orig_right = BTreePageHeader::right_child(parent);

    for (uint16_t i = 0u; i < total_n; i++) {
        if (i == ins_idx) {
            entries[i] = Entry{left_pgno, sep_rowid};
        } else {
            uint16_t src_i = (i < ins_idx) ? i : (uint16_t)(i - 1u);
            const uint8_t *c = parent + BTreePageHeader::cell_ptr(parent, src_i);
            uint32_t ch = get_be32(c);
            uint64_t k = 0ULL;
            get_varint64(c + 4, &k);
            if (i == ins_idx + 1u) {
                ch = right_pgno;
            }
            entries[i] = Entry{ch, k};
        }
    }
    uint32_t new_right_child = (ins_idx == n) ? right_pgno : orig_right;

    uint16_t mid = total_n >> 1;
    uint64_t promo_key = entries[mid].key;
    uint32_t left_right_child = entries[mid].child;

    uint32_t sib_pgno = alloc_page(PAGE_TYPE_INTERIOR_TABLE);
    if (sib_pgno == INVALID_PGNO) return false;
    uint8_t *sib = page_mut(sib_pgno);

    /* Rebuild left interior page (frame.pgno) with entries [0..mid) */
    for (uint32_t i = 0u; i < SQLITE_PAGE_SIZE; i++) parent[i] = 0u;
    BTreePageHeader::set_type(parent, PAGE_TYPE_INTERIOR_TABLE);
    BTreePageHeader::set_right_child(parent, left_right_child);
    uint16_t l_off = (uint16_t)SQLITE_PAGE_SIZE;
    for (uint16_t i = 0u; i < mid; i++) {
        uint8_t cbuf[16];
        put_be32(cbuf, entries[i].child);
        uint32_t sz = 4u + put_varint64(cbuf + 4, entries[i].key);
        l_off = (uint16_t)(l_off - sz);
        for (uint32_t b = 0u; b < sz; b++) parent[l_off + b] = cbuf[b];
        BTreePageHeader::set_cell_ptr(parent, i, l_off);
    }
    BTreePageHeader::set_num_cells(parent, mid);
    BTreePageHeader::set_content_offset(parent, l_off);

    /* Populate right interior page (sib_pgno) with entries [mid+1..total_n) */
    uint16_t r_cnt = (uint16_t)(total_n - mid - 1u);
    BTreePageHeader::set_right_child(sib, new_right_child);
    uint16_t r_off = (uint16_t)SQLITE_PAGE_SIZE;
    for (uint16_t i = 0u; i < r_cnt; i++) {
        uint16_t g = (uint16_t)(mid + 1u + i);
        uint8_t cbuf[16];
        put_be32(cbuf, entries[g].child);
        uint32_t sz = 4u + put_varint64(cbuf + 4, entries[g].key);
        r_off = (uint16_t)(r_off - sz);
        for (uint32_t b = 0u; b < sz; b++) sib[r_off + b] = cbuf[b];
        BTreePageHeader::set_cell_ptr(sib, i, r_off);
    }
    BTreePageHeader::set_num_cells(sib, r_cnt);
    BTreePageHeader::set_content_offset(sib, r_off);

    return insert_into_parent(path, path_len - 1u, frame.pgno, promo_key, sib_pgno);
}
