#pragma once

#include "wal_types.hpp"

namespace wal {

class PageStore {
public:
    SlottedPage *disk_pages;
    SlottedPage *buf_pages;
    bool *dirty;
    Lsn *buf_rec_lsn;

    void init();
    void reset_pages();

    uint32_t compute_page_checksum(const SlottedPage &p) const;
    bool verify_page_checksum(const SlottedPage &p) const;

    void apply_insert(bool on_disk, PageId pid, uint16_t slot_id, const uint8_t *data, uint16_t len, Lsn lsn);
    void apply_update(bool on_disk, PageId pid, uint16_t slot_id, const uint8_t *data, uint16_t len, Lsn lsn);
    void apply_delete(bool on_disk, PageId pid, uint16_t slot_id, Lsn lsn);

    void read_slot(bool on_disk, PageId pid, uint16_t slot_id, uint8_t *out, uint16_t &out_len) const;

    void flush_page(PageId pid);
    void flush_all();
    void crash_lose_buffer();
};

} // namespace wal
