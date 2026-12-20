#include "page_store.hpp"
#include "xxhash.h"

namespace wal {

void PageStore::init() {
    disk_pages = static_cast<SlottedPage *>(glorp_calloc(NUM_PAGES, sizeof(SlottedPage)));
    buf_pages = static_cast<SlottedPage *>(glorp_calloc(NUM_PAGES, sizeof(SlottedPage)));
    dirty = static_cast<bool *>(glorp_calloc(NUM_PAGES, sizeof(bool)));
    buf_rec_lsn = static_cast<Lsn *>(glorp_calloc(NUM_PAGES, sizeof(Lsn)));
    reset_pages();
}

void PageStore::reset_pages() {
    for (uint32_t i = 0; i < NUM_PAGES; ++i) {
        SlottedPage &dp = disk_pages[i];
        for (size_t b = 0; b < sizeof(SlottedPage); ++b) {
            reinterpret_cast<uint8_t *>(&dp)[b] = 0;
        }
        dp.hdr.page_id = i;
        dp.hdr.page_lsn = INVALID_LSN;
        dp.hdr.slot_count = 0;
        dp.hdr.free_ptr = 0;
        dp.hdr.checksum = compute_page_checksum(dp);
        buf_pages[i] = dp;
        dirty[i] = false;
        buf_rec_lsn[i] = INVALID_LSN;
    }
}

uint32_t PageStore::compute_page_checksum(const SlottedPage &p) const {
    SlottedPage copy = p;
    copy.hdr.checksum = 0;
    return XXH32(&copy, sizeof(SlottedPage), 0x9E3779B1u);
}

bool PageStore::verify_page_checksum(const SlottedPage &p) const {
    return p.hdr.checksum == compute_page_checksum(p);
}

void PageStore::apply_insert(bool on_disk, PageId pid, uint16_t slot_id, const uint8_t *data, uint16_t len, Lsn lsn) {
    SlottedPage &p = on_disk ? disk_pages[pid] : buf_pages[pid];
    if (slot_id >= MAX_SLOTS || len > MAX_PAYLOAD) return;

    uint16_t off = static_cast<uint16_t>(slot_id * MAX_PAYLOAD);
    if (off + len > sizeof(p.data)) {
        off = 0;
    }
    for (uint16_t i = 0; i < len; ++i) {
        p.data[off + i] = data[i];
    }
    p.slots[slot_id].offset = off;
    p.slots[slot_id].length = len;
    p.slots[slot_id].occupied = 1;
    if (slot_id + 1 > p.hdr.slot_count) {
        p.hdr.slot_count = static_cast<uint16_t>(slot_id + 1);
    }
    if (off + len > p.hdr.free_ptr) {
        p.hdr.free_ptr = static_cast<uint16_t>(off + len);
    }
    p.hdr.page_lsn = lsn;
    p.hdr.checksum = compute_page_checksum(p);

    if (!on_disk) {
        if (!dirty[pid]) {
            dirty[pid] = true;
            buf_rec_lsn[pid] = lsn;
        }
    }
}

void PageStore::apply_update(bool on_disk, PageId pid, uint16_t slot_id, const uint8_t *data, uint16_t len, Lsn lsn) {
    SlottedPage &p = on_disk ? disk_pages[pid] : buf_pages[pid];
    if (slot_id >= MAX_SLOTS || len > MAX_PAYLOAD) return;

    uint16_t off = static_cast<uint16_t>(slot_id * MAX_PAYLOAD);
    if (off + len > sizeof(p.data)) {
        off = 0;
    }
    for (uint16_t i = 0; i < len; ++i) {
        p.data[off + i] = data[i];
    }
    p.slots[slot_id].offset = off;
    p.slots[slot_id].length = len;
    p.slots[slot_id].occupied = 1;
    if (slot_id + 1 > p.hdr.slot_count) {
        p.hdr.slot_count = static_cast<uint16_t>(slot_id + 1);
    }
    p.hdr.page_lsn = lsn;
    p.hdr.checksum = compute_page_checksum(p);

    if (!on_disk) {
        if (!dirty[pid]) {
            dirty[pid] = true;
            buf_rec_lsn[pid] = lsn;
        }
    }
}

void PageStore::apply_delete(bool on_disk, PageId pid, uint16_t slot_id, Lsn lsn) {
    SlottedPage &p = on_disk ? disk_pages[pid] : buf_pages[pid];
    if (slot_id >= MAX_SLOTS) return;

    if (p.slots[slot_id].occupied) {
        uint16_t off = p.slots[slot_id].offset;
        uint16_t len = p.slots[slot_id].length;
        for (uint16_t i = 0; i < len && off + i < sizeof(p.data); ++i) {
            p.data[off + i] = 0;
        }
    }
    p.slots[slot_id].occupied = 0;
    p.slots[slot_id].length = 0;
    p.hdr.page_lsn = lsn;
    p.hdr.checksum = compute_page_checksum(p);

    if (!on_disk) {
        if (!dirty[pid]) {
            dirty[pid] = true;
            buf_rec_lsn[pid] = lsn;
        }
    }
}

void PageStore::read_slot(bool on_disk, PageId pid, uint16_t slot_id, uint8_t *out, uint16_t &out_len) const {
    const SlottedPage &p = on_disk ? disk_pages[pid] : buf_pages[pid];
    if (slot_id >= MAX_SLOTS || !p.slots[slot_id].occupied) {
        out_len = 0;
        return;
    }
    uint16_t off = p.slots[slot_id].offset;
    uint16_t len = p.slots[slot_id].length;
    if (len > MAX_PAYLOAD) len = MAX_PAYLOAD;
    for (uint16_t i = 0; i < len && off + i < sizeof(p.data); ++i) {
        out[i] = p.data[off + i];
    }
    out_len = len;
}

void PageStore::flush_page(PageId pid) {
    if (pid >= NUM_PAGES) return;
    disk_pages[pid] = buf_pages[pid];
    dirty[pid] = false;
    buf_rec_lsn[pid] = INVALID_LSN;
}

void PageStore::flush_all() {
    for (uint32_t i = 0; i < NUM_PAGES; ++i) {
        if (dirty[i]) {
            flush_page(i);
        }
    }
}

void PageStore::crash_lose_buffer() {
    for (uint32_t i = 0; i < NUM_PAGES; ++i) {
        buf_pages[i] = disk_pages[i];
        dirty[i] = false;
        buf_rec_lsn[i] = INVALID_LSN;
    }
}

} // namespace wal
