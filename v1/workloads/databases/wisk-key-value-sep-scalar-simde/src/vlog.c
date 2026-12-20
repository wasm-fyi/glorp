#include "wisckey.h"

static inline uint32_t align8(uint32_t x) {
    return (x + 7u) & ~7u;
}

static uint64_t compute_rec_checksum(const WiscKey *key, const uint8_t *val, uint32_t val_len, uint64_t seq) {
    uint64_t h = XXH64(key->bytes, WISC_KEY_BYTES, seq ^ 0xA5A55A5A12345678ULL);
    if (val_len > 0) {
        h ^= XXH64(val, val_len, h);
    }
    return h;
}

void vlog_init(VLog *vl) {
    vl->buf = (uint8_t *)glorp_malloc(VLOG_CAP);
    memset(vl->buf, 0, VLOG_CAP);
    vl->head_vaddr = 0;
    vl->tail_vaddr = 0;
    vl->bytes_written = 0;
    vl->bytes_reclaimed = 0;
    vl->records_gc_live = 0;
    vl->records_gc_dead = 0;
}

uint64_t vlog_used(const VLog *vl) {
    return vl->head_vaddr - vl->tail_vaddr;
}

static uint64_t vlog_append_raw(VLog *vl, const WiscKey *key, const uint8_t *val, uint32_t val_len, uint64_t seq) {
    uint32_t rec_size = (uint32_t)sizeof(VLogHeader) + align8(val_len);
    uint32_t head_off = (uint32_t)(vl->head_vaddr % VLOG_CAP);
    uint32_t rem = VLOG_CAP - head_off;

    if (rem < rec_size) {
        /* Write skip padding marker at end of ring buffer and wrap to 0 */
        if (rem >= 8u) {
            uint32_t pad[2] = { VLOG_PAD_MAGIC, rem };
            memcpy(vl->buf + head_off, pad, 8);
        }
        vl->head_vaddr += rem;
        head_off = 0;
    }

    uint64_t rec_vaddr = vl->head_vaddr;
    VLogHeader hdr;
    hdr.magic = VLOG_REC_MAGIC;
    hdr.val_len = val_len;
    hdr.seq = seq;
    hdr.checksum = compute_rec_checksum(key, val, val_len, seq);
    hdr.key = *key;

    memcpy(vl->buf + head_off, &hdr, sizeof(hdr));
    if (val_len > 0) {
        memcpy(vl->buf + head_off + sizeof(hdr), val, val_len);
    }

    vl->head_vaddr += rec_size;
    vl->bytes_written += rec_size;
    return rec_vaddr;
}

uint64_t vlog_append(VLog *vl, const WiscKey *key, const uint8_t *val, uint32_t val_len, uint64_t seq, WiscDb *db_for_gc) {
    uint32_t rec_size = (uint32_t)sizeof(VLogHeader) + align8(val_len);
    /* Run online GC when circular vLog occupancy exceeds 75% */
    if (db_for_gc && (vlog_used(vl) + rec_size + 4096u > (VLOG_CAP * 3u) / 4u)) {
        vlog_gc_step(db_for_gc, VLOG_CAP / 4u);
    }
    return vlog_append_raw(vl, key, val, val_len, seq);
}

bool vlog_read(const VLog *vl, uint64_t vaddr, const WiscKey *expected_key, uint32_t val_len, uint8_t *out_val) {
    if (vaddr < vl->tail_vaddr || vaddr >= vl->head_vaddr) return false;
    uint32_t off = (uint32_t)(vaddr % VLOG_CAP);
    if (off + sizeof(VLogHeader) > VLOG_CAP) return false;

    VLogHeader hdr;
    memcpy(&hdr, vl->buf + off, sizeof(hdr));
    if (hdr.magic != VLOG_REC_MAGIC || hdr.val_len != val_len) return false;
    if (wisc_key_cmp(&hdr.key, expected_key) != 0) return false;
    if (off + sizeof(VLogHeader) + val_len > VLOG_CAP) return false;

    const uint8_t *val_ptr = vl->buf + off + sizeof(VLogHeader);
    if (compute_rec_checksum(&hdr.key, val_ptr, val_len, hdr.seq) != hdr.checksum) {
        return false;
    }
    if (out_val && val_len > 0) {
        memcpy(out_val, val_ptr, val_len);
    }
    return true;
}

uint32_t vlog_gc_step(WiscDb *db, uint32_t max_scan_bytes) {
    VLog *vl = &db->vlog;
    uint32_t scanned = 0;
    uint8_t tmp_val[1024];

    while (scanned < max_scan_bytes && vl->tail_vaddr < vl->head_vaddr) {
        uint32_t off = (uint32_t)(vl->tail_vaddr % VLOG_CAP);
        uint32_t rem = VLOG_CAP - off;
        if (rem < sizeof(VLogHeader)) {
            vl->tail_vaddr += rem;
            vl->bytes_reclaimed += rem;
            scanned += rem;
            continue;
        }

        uint32_t magic;
        memcpy(&magic, vl->buf + off, sizeof(magic));
        if (magic == VLOG_PAD_MAGIC) {
            uint32_t skip = rem;
            vl->tail_vaddr += skip;
            vl->bytes_reclaimed += skip;
            scanned += skip;
            continue;
        }
        if (magic != VLOG_REC_MAGIC) {
            /* Unexpected boundary */
            break;
        }

        VLogHeader hdr;
        memcpy(&hdr, vl->buf + off, sizeof(hdr));
        uint32_t rec_size = (uint32_t)sizeof(VLogHeader) + align8(hdr.val_len);
        if (off + rec_size > VLOG_CAP) {
            vl->tail_vaddr += rem;
            vl->bytes_reclaimed += rem;
            scanned += rem;
            continue;
        }

        uint64_t cur_vaddr = vl->tail_vaddr;
        LsmEntry meta;
        bool is_live = false;
        if (wisc_db_get_meta(db, &hdr.key, &meta)) {
            if (!meta.tombstone && meta.vaddr == cur_vaddr && meta.val_len == hdr.val_len) {
                is_live = true;
            }
        }

        if (is_live && hdr.val_len <= sizeof(tmp_val)) {
            const uint8_t *val_ptr = vl->buf + off + sizeof(VLogHeader);
            if (compute_rec_checksum(&hdr.key, val_ptr, hdr.val_len, hdr.seq) == hdr.checksum) {
                memcpy(tmp_val, val_ptr, hdr.val_len);
                uint64_t new_seq = ++db->next_seq;
                uint64_t new_vaddr = vlog_append_raw(vl, &hdr.key, tmp_val, hdr.val_len, new_seq);
                /* Update LSM index pointer to new vLog head */
                LsmEntry updated;
                updated.key = hdr.key;
                updated.vaddr = new_vaddr;
                updated.seq = new_seq;
                updated.val_len = hdr.val_len;
                updated.tombstone = 0;
                /* Insert directly into memtable (flushing if needed) */
                extern void wisc_lsm_insert_entry(WiscDb *db, const LsmEntry *ent);
                wisc_lsm_insert_entry(db, &updated);
                vl->records_gc_live++;
            }
        } else {
            vl->records_gc_dead++;
        }

        vl->tail_vaddr += rec_size;
        vl->bytes_reclaimed += rec_size;
        scanned += rec_size;
    }

    return scanned;
}
