#include "binlog_wire.h"
#include "glorp_shim.h"
#include "zlib.h"
#include <string.h>

static inline void put_u16_le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
}

static inline void put_u24_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
    p[2] = (uint8_t)((v >> 16) & 0xFF);
}

static inline void put_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFF);
    p[1] = (uint8_t)((v >> 8) & 0xFF);
    p[2] = (uint8_t)((v >> 16) & 0xFF);
    p[3] = (uint8_t)((v >> 24) & 0xFF);
}

static inline void put_u48_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 6; i++) p[i] = (uint8_t)((v >> (i * 8)) & 0xFF);
}

static inline void put_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) p[i] = (uint8_t)((v >> (i * 8)) & 0xFF);
}

static inline void put_u32_be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xFF);
    p[1] = (uint8_t)((v >> 16) & 0xFF);
    p[2] = (uint8_t)((v >> 8) & 0xFF);
    p[3] = (uint8_t)(v & 0xFF);
}

static inline uint16_t get_u16_le(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static inline uint32_t get_u24_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16);
}

static inline uint32_t get_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline uint64_t get_u48_le(const uint8_t *p) {
    uint64_t v = 0;
    for (int i = 0; i < 6; i++) v |= ((uint64_t)p[i]) << (i * 8);
    return v;
}

static inline uint64_t get_u64_le(const uint8_t *p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) v |= ((uint64_t)p[i]) << (i * 8);
    return v;
}

static inline uint32_t get_u32_be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

size_t write_lenenc_int(uint8_t *dst, uint64_t v) {
    if (v < 251ULL) {
        dst[0] = (uint8_t)v;
        return 1;
    } else if (v < (1ULL << 16)) {
        dst[0] = 0xFC;
        put_u16_le(dst + 1, (uint16_t)v);
        return 3;
    } else if (v < (1ULL << 24)) {
        dst[0] = 0xFD;
        put_u24_le(dst + 1, (uint32_t)v);
        return 4;
    } else {
        dst[0] = 0xFE;
        put_u64_le(dst + 1, v);
        return 9;
    }
}

bool read_lenenc_int(BinlogReader *r, uint64_t *out) {
    if (r->pos >= r->len) return false;
    uint8_t b = r->buf[r->pos++];
    if (b < 251) {
        *out = b;
        return true;
    } else if (b == 0xFC) {
        if (r->pos + 2 > r->len) return false;
        *out = get_u16_le(r->buf + r->pos);
        r->pos += 2;
        return true;
    } else if (b == 0xFD) {
        if (r->pos + 3 > r->len) return false;
        *out = get_u24_le(r->buf + r->pos);
        r->pos += 3;
        return true;
    } else if (b == 0xFE) {
        if (r->pos + 8 > r->len) return false;
        *out = get_u64_le(r->buf + r->pos);
        r->pos += 8;
        return true;
    }
    return false;
}

static bool write_bytes(BinlogWriter *w, const void *src, size_t n) {
    if (w->len + n > w->cap) return false;
    memcpy(w->buf + w->len, src, n);
    w->len += n;
    return true;
}

/* Finalize an event at event_start: patch event_size + next_pos + append zlib CRC32 */
static bool finish_event(BinlogWriter *w, size_t event_start, uint32_t timestamp,
                         uint8_t event_type, uint32_t server_id, uint16_t flags) {
    if (w->len + BINLOG_CRC_LEN > w->cap) return false;
    uint32_t total_size = (uint32_t)(w->len - event_start + BINLOG_CRC_LEN);
    uint32_t next_pos = (uint32_t)(event_start + total_size);
    uint8_t *hdr = w->buf + event_start;
    put_u32_le(hdr + 0, timestamp);
    hdr[4] = event_type;
    put_u32_le(hdr + 5, server_id);
    put_u32_le(hdr + 9, total_size);
    put_u32_le(hdr + 13, next_pos);
    put_u16_le(hdr + 17, flags);

    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, hdr, (uInt)(w->len - event_start));
    put_u32_le(w->buf + w->len, (uint32_t)crc);
    w->len += BINLOG_CRC_LEN;
    return true;
}

static size_t encode_datetime2(uint8_t *dst, uint32_t sec_since_epoch, uint32_t usec, uint8_t fsp) {
    uint64_t day_sec = sec_since_epoch % 86400U;
    uint64_t days = sec_since_epoch / 86400U;
    uint64_t year = 2024ULL + (days / 365ULL);
    uint64_t mon = 1ULL + ((days % 365ULL) / 31ULL);
    uint64_t mday = 1ULL + ((days % 365ULL) % 31ULL);
    uint64_t hr = day_sec / 3600ULL;
    uint64_t mn = (day_sec % 3600ULL) / 60ULL;
    uint64_t sc = day_sec % 60ULL;

    uint64_t ym = year * 13ULL + mon;
    uint64_t packed = ext_datetime2_bias() |
                      ((ym & 0x1FFFFULL) << 22) |
                      ((mday & 0x1FULL) << 17) |
                      ((hr & 0x1FULL) << 12) |
                      ((mn & 0x3FULL) << 6) |
                      (sc & 0x3FULL);
    for (int i = 0; i < 5; i++) {
        dst[i] = (uint8_t)((packed >> (32 - i * 8)) & 0xFF);
    }
    if (fsp == 0) return 5;
    if (fsp <= 2) {
        dst[5] = (uint8_t)(usec / 10000U);
        return 6;
    }
    if (fsp <= 4) {
        uint16_t frac = (uint16_t)(usec / 100U);
        dst[5] = (uint8_t)(frac >> 8);
        dst[6] = (uint8_t)(frac & 0xFF);
        return 7;
    }
    dst[5] = (uint8_t)((usec >> 16) & 0xFF);
    dst[6] = (uint8_t)((usec >> 8) & 0xFF);
    dst[7] = (uint8_t)(usec & 0xFF);
    return 8;
}

static size_t encode_table_map_payload(uint8_t *dst, const TableMapDef *t) {
    size_t p = 0;
    put_u48_le(dst + p, t->table_id); p += 6;
    put_u16_le(dst + p, t->flags); p += 2;
    uint8_t dbl = (uint8_t)strlen(t->db_name);
    dst[p++] = dbl;
    memcpy(dst + p, t->db_name, dbl); p += dbl;
    dst[p++] = 0;
    uint8_t tbl = (uint8_t)strlen(t->tbl_name);
    dst[p++] = tbl;
    memcpy(dst + p, t->tbl_name, tbl); p += tbl;
    dst[p++] = 0;
    p += write_lenenc_int(dst + p, t->col_count);
    for (uint8_t i = 0; i < t->col_count; i++) dst[p++] = t->col_types[i];

    uint8_t meta_buf[MAX_COLS * 2];
    size_t mp = 0;
    for (uint8_t i = 0; i < t->col_count; i++) {
        uint8_t ty = t->col_types[i];
        if (ty == MYSQL_TYPE_VARCHAR) {
            put_u16_le(meta_buf + mp, t->col_meta[i]);
            mp += 2;
        } else if (ty == MYSQL_TYPE_TIMESTAMP2 || ty == MYSQL_TYPE_DATETIME2 || ty == MYSQL_TYPE_BLOB) {
            meta_buf[mp++] = (uint8_t)(t->col_meta[i] & 0xFF);
        }
    }
    p += write_lenenc_int(dst + p, mp);
    memcpy(dst + p, meta_buf, mp);
    p += mp;
    size_t bmap_bytes = (t->col_count + 7) / 8;
    memcpy(dst + p, t->null_bitmap, bmap_bytes);
    p += bmap_bytes;
    return p;
}

static size_t encode_row_payload(uint8_t *dst, const TableMapDef *t, const RowRecord *row) {
    size_t p = 0;
    uint32_t present_cols = simd_count_present_cols(row->present_bitmap, (t->col_count + 7) / 8);
    size_t null_bytes = (present_cols + 7) / 8;
    memcpy(dst + p, row->null_bitmap, null_bytes);
    p += null_bytes;

    uint32_t bit_idx = 0;
    for (uint8_t c = 0; c < t->col_count; c++) {
        if (((row->present_bitmap[c >> 3] >> (c & 7)) & 1) == 0) continue;
        bool is_null = ((row->null_bitmap[bit_idx >> 3] >> (bit_idx & 7)) & 1) != 0;
        bit_idx++;
        if (is_null) continue;

        uint8_t ty = t->col_types[c];
        switch (ty) {
        case MYSQL_TYPE_TINY:
            dst[p++] = (uint8_t)(row->col_i64[c] & 0xFF);
            break;
        case MYSQL_TYPE_SHORT:
            put_u16_le(dst + p, (uint16_t)row->col_i64[c]); p += 2;
            break;
        case MYSQL_TYPE_LONG:
            put_u32_le(dst + p, (uint32_t)row->col_i64[c]); p += 4;
            break;
        case MYSQL_TYPE_LONGLONG:
            put_u64_le(dst + p, (uint64_t)row->col_i64[c]); p += 8;
            break;
        case MYSQL_TYPE_VARCHAR: {
            uint16_t slen = row->str_len[c];
            if (t->col_meta[c] < 256) {
                dst[p++] = (uint8_t)slen;
            } else {
                put_u16_le(dst + p, slen); p += 2;
            }
            memcpy(dst + p, row->str_buf[c], slen); p += slen;
            break;
        }
        case MYSQL_TYPE_BLOB: {
            uint8_t pack_len = (uint8_t)(t->col_meta[c] & 0xFF);
            uint16_t slen = row->str_len[c];
            if (pack_len == 1) dst[p++] = (uint8_t)slen;
            else { put_u16_le(dst + p, slen); p += 2; }
            memcpy(dst + p, row->str_buf[c], slen); p += slen;
            break;
        }
        case MYSQL_TYPE_TIMESTAMP2: {
            put_u32_be(dst + p, row->col_ts_sec[c]); p += 4;
            uint8_t fsp = (uint8_t)(t->col_meta[c] & 0xFF);
            if (fsp >= 1 && fsp <= 2) dst[p++] = (uint8_t)(row->col_ts_usec[c] / 10000U);
            else if (fsp >= 3 && fsp <= 4) {
                uint16_t f = (uint16_t)(row->col_ts_usec[c] / 100U);
                dst[p++] = (uint8_t)(f >> 8); dst[p++] = (uint8_t)(f & 0xFF);
            } else if (fsp >= 5) {
                dst[p++] = (uint8_t)((row->col_ts_usec[c] >> 16) & 0xFF);
                dst[p++] = (uint8_t)((row->col_ts_usec[c] >> 8) & 0xFF);
                dst[p++] = (uint8_t)(row->col_ts_usec[c] & 0xFF);
            }
            break;
        }
        case MYSQL_TYPE_DATETIME2:
            p += encode_datetime2(dst + p, row->col_ts_sec[c], row->col_ts_usec[c], (uint8_t)(t->col_meta[c] & 0xFF));
            break;
        default:
            break;
        }
    }
    return p;
}

size_t binlog_encode_stream(uint8_t *out_buf, size_t out_cap, uint32_t server_id,
                            const TableMapDef *tables, size_t num_tables,
                            const RowRecord *rows, size_t num_rows) {
    BinlogWriter w = { out_buf, out_cap, 0 };
    uint32_t magic = ext_binlog_magic_le();
    uint8_t hdr_zero[BINLOG_HEADER_LEN] = {0};
    uint8_t scratch[2048];

    if (out_cap < 4) return 0;
    put_u32_le(w.buf, magic);
    w.len = 4;

    /* 1. FORMAT_DESCRIPTION_EVENT (binlog v4) */
    size_t fde_start = w.len;
    write_bytes(&w, hdr_zero, BINLOG_HEADER_LEN);
    uint8_t fde_body[57];
    memset(fde_body, 0, sizeof(fde_body));
    put_u16_le(fde_body + 0, 4); /* binlog-version = 4 */
    memcpy(fde_body + 2, "8.0.36-glorp-binlog", 19);
    put_u32_le(fde_body + 52, 1734500000U);
    fde_body[56] = (uint8_t)BINLOG_HEADER_LEN;
    write_bytes(&w, fde_body, sizeof(fde_body));
    uint8_t post_hdr_lens[32];
    memset(post_hdr_lens, 0, sizeof(post_hdr_lens));
    post_hdr_lens[BINLOG_ROTATE_EVENT - 1] = 8;
    post_hdr_lens[BINLOG_FORMAT_DESCRIPTION_EVENT - 1] = 84;
    post_hdr_lens[BINLOG_TABLE_MAP_EVENT - 1] = 8;
    post_hdr_lens[BINLOG_WRITE_ROWS_EVENT_V2 - 1] = 10;
    post_hdr_lens[BINLOG_UPDATE_ROWS_EVENT_V2 - 1] = 10;
    write_bytes(&w, post_hdr_lens, sizeof(post_hdr_lens));
    uint8_t alg = 1; /* BINLOG_CHECKSUM_ALG_CRC32 */
    write_bytes(&w, &alg, 1);
    finish_event(&w, fde_start, 1734500000U, BINLOG_FORMAT_DESCRIPTION_EVENT, server_id, 0);

    /* 2. Emit TABLE_MAP_EVENT + WRITE_ROWS_EVENT_V2 batches per table */
    size_t rows_per_tbl = num_rows / num_tables;
    for (size_t ti = 0; ti < num_tables; ti++) {
        const TableMapDef *t = &tables[ti];
        size_t tm_start = w.len;
        write_bytes(&w, hdr_zero, BINLOG_HEADER_LEN);
        size_t tm_len = encode_table_map_payload(scratch, t);
        write_bytes(&w, scratch, tm_len);
        finish_event(&w, tm_start, 1734500001U + (uint32_t)ti, BINLOG_TABLE_MAP_EVENT, server_id, 0);

        size_t base_row = ti * rows_per_tbl;
        size_t end_row = (ti + 1 == num_tables) ? num_rows : (base_row + rows_per_tbl);

        for (size_t r0 = base_row; r0 < end_row; r0 += 4) {
            size_t wr_start = w.len;
            write_bytes(&w, hdr_zero, BINLOG_HEADER_LEN);
            uint8_t wr_hdr[16];
            size_t wh = 0;
            put_u48_le(wr_hdr + wh, t->table_id); wh += 6;
            put_u16_le(wr_hdr + wh, 0x0001); wh += 2; /* STMT_END_F */
            put_u16_le(wr_hdr + wh, 2); wh += 2;      /* extra-data-len = 2 (no extra bytes) */
            write_bytes(&w, wr_hdr, wh);

            size_t lenenc_n = write_lenenc_int(scratch, t->col_count);
            size_t bmap_bytes = (t->col_count + 7) / 8;
            memcpy(scratch + lenenc_n, rows[r0].present_bitmap, bmap_bytes);
            write_bytes(&w, scratch, lenenc_n + bmap_bytes);

            size_t batch_end = r0 + 4 < end_row ? r0 + 4 : end_row;
            for (size_t ri = r0; ri < batch_end; ri++) {
                size_t rl = encode_row_payload(scratch, t, &rows[ri]);
                write_bytes(&w, scratch, rl);
            }
            finish_event(&w, wr_start, 1734500010U + (uint32_t)r0, BINLOG_WRITE_ROWS_EVENT_V2, server_id, 0);
        }
    }

    /* 3. ROTATE_EVENT */
    size_t rot_start = w.len;
    write_bytes(&w, hdr_zero, BINLOG_HEADER_LEN);
    uint8_t rot_pos[8];
    put_u64_le(rot_pos, 4ULL);
    write_bytes(&w, rot_pos, 8);
    const char *next_bin = "mysql-bin.000048";
    write_bytes(&w, next_bin, strlen(next_bin));
    finish_event(&w, rot_start, 1734500999U, BINLOG_ROTATE_EVENT, server_id, 0);

    return w.len;
}

bool binlog_decode_stream(const uint8_t *in_buf, size_t in_len, BinlogDecodeStats *stats) {
    memset(stats, 0, sizeof(*stats));
    if (in_len < 4 + ext_event_overhead()) return false;
    if (get_u32_le(in_buf) != ext_binlog_magic_le()) return false;

    TableMapDef active_tables[8];
    size_t num_active = 0;
    uint64_t acc = glorp_fnv1a64_init();
    size_t pos = 4;

    while (pos + BINLOG_HEADER_LEN + BINLOG_CRC_LEN <= in_len) {
        const uint8_t *hdr = in_buf + pos;
        uint32_t ts = get_u32_le(hdr + 0);
        uint8_t ev_type = hdr[4];
        uint32_t srv = get_u32_le(hdr + 5);
        uint32_t ev_size = get_u32_le(hdr + 9);
        uint32_t next_pos = get_u32_le(hdr + 13);

        if (ev_size < BINLOG_HEADER_LEN + BINLOG_CRC_LEN || pos + ev_size > in_len) return false;
        if (next_pos != (uint32_t)(pos + ev_size)) return false;

        uLong calc_crc = crc32(0L, Z_NULL, 0);
        calc_crc = crc32(calc_crc, hdr, (uInt)(ev_size - BINLOG_CRC_LEN));
        uint32_t wire_crc = get_u32_le(hdr + ev_size - BINLOG_CRC_LEN);
        if ((uint32_t)calc_crc == wire_crc) stats->crc_ok++;
        else { stats->crc_fail++; return false; }

        stats->events_parsed++;
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)ev_type << 32) ^ ts ^ srv ^ wire_crc);

        const uint8_t *body = hdr + BINLOG_HEADER_LEN;
        size_t body_len = ev_size - BINLOG_HEADER_LEN - BINLOG_CRC_LEN;
        BinlogReader r = { body, body_len, 0 };

        if (ev_type == BINLOG_TABLE_MAP_EVENT && body_len >= 10 && num_active < 8) {
            TableMapDef *t = &active_tables[num_active++];
            memset(t, 0, sizeof(*t));
            t->table_id = get_u48_le(r.buf + r.pos); r.pos += 6;
            t->flags = get_u16_le(r.buf + r.pos); r.pos += 2;
            uint8_t dbl = r.buf[r.pos++];
            size_t copy_db = dbl < 31 ? dbl : 31;
            memcpy(t->db_name, r.buf + r.pos, copy_db);
            r.pos += dbl + 1;
            uint8_t tbl = r.buf[r.pos++];
            size_t copy_tb = tbl < 31 ? tbl : 31;
            memcpy(t->tbl_name, r.buf + r.pos, copy_tb);
            r.pos += tbl + 1;
            uint64_t cc = 0;
            if (!read_lenenc_int(&r, &cc) || cc > MAX_COLS) return false;
            t->col_count = (uint8_t)cc;
            if (r.pos + cc > r.len) return false;
            memcpy(t->col_types, r.buf + r.pos, (size_t)cc);
            r.pos += (size_t)cc;
            uint64_t mlen = 0;
            if (!read_lenenc_int(&r, &mlen) || r.pos + mlen > r.len) return false;
            size_t m_end = r.pos + (size_t)mlen;
            for (uint8_t c = 0; c < t->col_count; c++) {
                uint8_t ty = t->col_types[c];
                if (ty == MYSQL_TYPE_VARCHAR && r.pos + 2 <= m_end) {
                    t->col_meta[c] = get_u16_le(r.buf + r.pos); r.pos += 2;
                } else if ((ty == MYSQL_TYPE_TIMESTAMP2 || ty == MYSQL_TYPE_DATETIME2 || ty == MYSQL_TYPE_BLOB) && r.pos < m_end) {
                    t->col_meta[c] = r.buf[r.pos++];
                }
            }
            r.pos = m_end;
            size_t nb = (t->col_count + 7) / 8;
            if (r.pos + nb <= r.len) {
                memcpy(t->null_bitmap, r.buf + r.pos, nb);
                r.pos += nb;
            }
            stats->table_maps_parsed++;
            acc = glorp_fnv1a64_bytes(acc, t->tbl_name, strlen(t->tbl_name));
        } else if (ev_type == BINLOG_WRITE_ROWS_EVENT_V2 && body_len >= 10) {
            uint64_t tid = get_u48_le(r.buf + r.pos); r.pos += 6;
            r.pos += 2; /* flags */
            uint16_t extra_len = get_u16_le(r.buf + r.pos); r.pos += 2;
            if (extra_len >= 2) r.pos += (extra_len - 2);
            const TableMapDef *t = NULL;
            for (size_t ti = 0; ti < num_active; ti++) {
                if (active_tables[ti].table_id == tid) { t = &active_tables[ti]; break; }
            }
            if (!t) return false;

            uint64_t ncols = 0;
            if (!read_lenenc_int(&r, &ncols) || ncols != t->col_count) return false;
            size_t pbytes = (ncols + 7) / 8;
            if (r.pos + pbytes > r.len) return false;
            const uint8_t *present_bmap = r.buf + r.pos;
            r.pos += pbytes;
            uint32_t present_cnt = simd_count_present_cols(present_bmap, pbytes);
            size_t nbytes = (present_cnt + 7) / 8;

            while (r.pos + nbytes <= r.len) {
                size_t row_start = r.pos;
                const uint8_t *null_bmap = r.buf + r.pos;
                r.pos += nbytes;
                uint32_t bit_idx = 0;
                uint64_t row_hash = tid;
                for (uint8_t c = 0; c < t->col_count; c++) {
                    if (((present_bmap[c >> 3] >> (c & 7)) & 1) == 0) continue;
                    bool is_null = ((null_bmap[bit_idx >> 3] >> (bit_idx & 7)) & 1) != 0;
                    bit_idx++;
                    if (is_null) { stats->null_fields++; continue; }
                    uint8_t ty = t->col_types[c];
                    if (ty == MYSQL_TYPE_TINY) {
                        if (r.pos + 1 > r.len) return false;
                        row_hash = glorp_fnv1a64_u64(row_hash, r.buf[r.pos++]);
                    } else if (ty == MYSQL_TYPE_SHORT) {
                        if (r.pos + 2 > r.len) return false;
                        row_hash = glorp_fnv1a64_u64(row_hash, get_u16_le(r.buf + r.pos)); r.pos += 2;
                    } else if (ty == MYSQL_TYPE_LONG) {
                        if (r.pos + 4 > r.len) return false;
                        row_hash = glorp_fnv1a64_u64(row_hash, get_u32_le(r.buf + r.pos)); r.pos += 4;
                    } else if (ty == MYSQL_TYPE_LONGLONG) {
                        if (r.pos + 8 > r.len) return false;
                        row_hash = glorp_fnv1a64_u64(row_hash, get_u64_le(r.buf + r.pos)); r.pos += 8;
                    } else if (ty == MYSQL_TYPE_VARCHAR) {
                        uint16_t slen = 0;
                        if (t->col_meta[c] < 256) slen = r.buf[r.pos++];
                        else { slen = get_u16_le(r.buf + r.pos); r.pos += 2; }
                        if (r.pos + slen > r.len) return false;
                        row_hash = glorp_fnv1a64_bytes(row_hash, r.buf + r.pos, slen);
                        r.pos += slen;
                    } else if (ty == MYSQL_TYPE_BLOB) {
                        uint8_t plen = (uint8_t)(t->col_meta[c] & 0xFF);
                        uint16_t slen = (plen == 1) ? r.buf[r.pos++] : (get_u16_le(r.buf + r.pos));
                        if (plen != 1) r.pos += 2;
                        if (r.pos + slen > r.len) return false;
                        row_hash = glorp_fnv1a64_bytes(row_hash, r.buf + r.pos, slen);
                        r.pos += slen;
                    } else if (ty == MYSQL_TYPE_TIMESTAMP2) {
                        if (r.pos + 4 > r.len) return false;
                        uint32_t sec = get_u32_be(r.buf + r.pos); r.pos += 4;
                        uint8_t fsp = (uint8_t)(t->col_meta[c] & 0xFF);
                        size_t fb = (fsp + 1) / 2;
                        if (r.pos + fb > r.len) return false;
                        row_hash = glorp_fnv1a64_u64(row_hash, sec);
                        row_hash = glorp_fnv1a64_bytes(row_hash, r.buf + r.pos, fb);
                        r.pos += fb;
                    } else if (ty == MYSQL_TYPE_DATETIME2) {
                        uint8_t fsp = (uint8_t)(t->col_meta[c] & 0xFF);
                        size_t db = 5 + (fsp + 1) / 2;
                        if (r.pos + db > r.len) return false;
                        row_hash = glorp_fnv1a64_bytes(row_hash, r.buf + r.pos, db);
                        r.pos += db;
                    }
                }
                size_t row_bytes = r.pos - row_start;
                uint64_t simd_h = simd_fold_row_bitmaps(present_bmap, null_bmap,
                                                        r.buf + row_start, row_bytes,
                                                        (uint32_t)row_hash);
                acc = glorp_fnv1a64_u64(acc, row_hash ^ simd_h);
                stats->rows_decoded++;
            }
        }

        pos += ev_size;
    }

    stats->digest = acc;
    return pos == in_len;
}
