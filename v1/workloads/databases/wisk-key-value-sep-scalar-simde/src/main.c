#include "wisckey.h"

static void make_key(WiscKey *out, uint32_t id) {
    /* Big-endian sortable 16-byte composite key: [bucket(4)][id(4)][tag(8)] */
    uint32_t bucket = (id * 2654435761u) & 0xFFu;
    out->bytes[0] = (uint8_t)(bucket >> 24);
    out->bytes[1] = (uint8_t)(bucket >> 16);
    out->bytes[2] = (uint8_t)(bucket >> 8);
    out->bytes[3] = (uint8_t)(bucket);
    out->bytes[4] = (uint8_t)(id >> 24);
    out->bytes[5] = (uint8_t)(id >> 16);
    out->bytes[6] = (uint8_t)(id >> 8);
    out->bytes[7] = (uint8_t)(id);
    uint64_t tag = XXH64(&id, sizeof(id), 0xCAFEBABEULL);
    memcpy(out->bytes + 8, &tag, 8);
}

static void fill_value(uint8_t *buf, uint32_t len, uint32_t id, uint32_t gen) {
    uint64_t rng = ((uint64_t)id << 32) | gen | 1ULL;
    for (uint32_t i = 0; i < len; i += 8) {
        uint64_t v = glorp_splitmix64(&rng);
        uint32_t n = (len - i < 8) ? (len - i) : 8;
        memcpy(buf + i, &v, n);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    WiscDb *db = (WiscDb *)glorp_malloc(sizeof(WiscDb));
    wisc_db_init(db);

    uint8_t val_buf[768];
    uint8_t read_buf[1024];
    uint64_t h = glorp_fnv1a64_init();

    /* Phase 1: Insert 900 keys with large values (192..576 bytes -> triggers vLog GC + L0/L1/L2 compaction) */
    for (uint32_t i = 0; i < 900; i++) {
        WiscKey k;
        make_key(&k, i);
        uint32_t vlen = 192u + ((i * 37u) % 384u);
        fill_value(val_buf, vlen, i, 1);
        wisc_db_put(db, &k, val_buf, vlen);
    }

    /* Phase 2: Overwrite 500 hot keys twice + delete 200 keys */
    for (uint32_t round = 2; round <= 3; round++) {
        for (uint32_t i = 0; i < 500; i++) {
            uint32_t id = (i * 7u) % 900u;
            WiscKey k;
            make_key(&k, id);
            uint32_t vlen = 220u + ((id + round * 53u) % 320u);
            fill_value(val_buf, vlen, id, round);
            wisc_db_put(db, &k, val_buf, vlen);
        }
    }
    for (uint32_t i = 0; i < 200; i++) {
        WiscKey k;
        make_key(&k, i * 4u + 1u);
        wisc_db_del(db, &k);
    }

    /* Explicit online vLog GC sweep */
    uint32_t gc_bytes = vlog_gc_step(db, VLOG_CAP / 3u);
    h = glorp_fnv1a64_u64(h, gc_bytes);

    /* Phase 3: Insert 300 more keys */
    for (uint32_t i = 900; i < 1200; i++) {
        WiscKey k;
        make_key(&k, i);
        uint32_t vlen = 256u + ((i * 19u) & 255u);
        fill_value(val_buf, vlen, i, 4);
        wisc_db_put(db, &k, val_buf, vlen);
    }

    /* Phase 4: Point lookups checking vLog integrity */
    uint32_t found_cnt = 0;
    uint32_t miss_cnt = 0;
    for (uint32_t i = 0; i < 1200; i++) {
        WiscKey k;
        make_key(&k, i);
        uint32_t out_len = 0;
        if (wisc_db_get(db, &k, read_buf, &out_len)) {
            found_cnt++;
            h = glorp_fnv1a64_u64(h, out_len);
            h = glorp_fnv1a64_u64(h, XXH64(read_buf, out_len, i));
        } else {
            miss_cnt++;
        }
    }

    /* Phase 5: Range scan over [bucket 16 .. bucket 64] */
    WiscKey lo, hi;
    memset(&lo, 0, sizeof(lo));
    memset(&hi, 0xFF, sizeof(hi));
    lo.bytes[3] = 16;
    hi.bytes[3] = 64;
    h = glorp_fnv1a64_u64(h, wisc_db_range_checksum(db, &lo, &hi));

    h = glorp_fnv1a64_u64(h, found_cnt);
    h = glorp_fnv1a64_u64(h, miss_cnt);
    h = glorp_fnv1a64_u64(h, db->compactions);
    h = glorp_fnv1a64_u64(h, db->vlog.bytes_written);
    h = glorp_fnv1a64_u64(h, db->vlog.bytes_reclaimed);
    h = glorp_fnv1a64_u64(h, db->vlog.records_gc_live);
    h = glorp_fnv1a64_u64(h, db->vlog.records_gc_dead);

    return h;
}
