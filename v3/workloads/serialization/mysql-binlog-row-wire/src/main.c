#include "binlog_wire.h"
#include "glorp_shim.h"
#include <string.h>

static void init_tables(TableMapDef *tables) {
    memset(tables, 0, sizeof(TableMapDef) * 3);

    /* Table 0: orders */
    tables[0].table_id = 0x100042ULL;
    tables[0].flags = 0x0001;
    strcpy(tables[0].db_name, "shop_prod");
    strcpy(tables[0].tbl_name, "orders");
    tables[0].col_count = 7;
    tables[0].col_types[0] = MYSQL_TYPE_LONGLONG;
    tables[0].col_types[1] = MYSQL_TYPE_LONG;
    tables[0].col_types[2] = MYSQL_TYPE_TINY;
    tables[0].col_types[3] = MYSQL_TYPE_VARCHAR;    tables[0].col_meta[3] = 255;
    tables[0].col_types[4] = MYSQL_TYPE_DATETIME2;  tables[0].col_meta[4] = 6;
    tables[0].col_types[5] = MYSQL_TYPE_TIMESTAMP2; tables[0].col_meta[5] = 3;
    tables[0].col_types[6] = MYSQL_TYPE_BLOB;       tables[0].col_meta[6] = 2;
    tables[0].null_bitmap[0] = 0x48;

    /* Table 1: ledger_entries */
    tables[1].table_id = 0x100099ULL;
    tables[1].flags = 0x0001;
    strcpy(tables[1].db_name, "billing_v3");
    strcpy(tables[1].tbl_name, "ledger_entries");
    tables[1].col_count = 6;
    tables[1].col_types[0] = MYSQL_TYPE_LONGLONG;
    tables[1].col_types[1] = MYSQL_TYPE_LONGLONG;
    tables[1].col_types[2] = MYSQL_TYPE_SHORT;
    tables[1].col_types[3] = MYSQL_TYPE_VARCHAR;    tables[1].col_meta[3] = 512;
    tables[1].col_types[4] = MYSQL_TYPE_TIMESTAMP2; tables[1].col_meta[4] = 6;
    tables[1].col_types[5] = MYSQL_TYPE_LONG;
    tables[1].null_bitmap[0] = 0x08;

    /* Table 2: telemetry_events */
    tables[2].table_id = 0x200777ULL;
    tables[2].flags = 0x0001;
    strcpy(tables[2].db_name, "obs_stream");
    strcpy(tables[2].tbl_name, "telemetry_events");
    tables[2].col_count = 8;
    tables[2].col_types[0] = MYSQL_TYPE_LONGLONG;
    tables[2].col_types[1] = MYSQL_TYPE_DATETIME2;  tables[2].col_meta[1] = 3;
    tables[2].col_types[2] = MYSQL_TYPE_LONG;
    tables[2].col_types[3] = MYSQL_TYPE_SHORT;
    tables[2].col_types[4] = MYSQL_TYPE_TINY;
    tables[2].col_types[5] = MYSQL_TYPE_VARCHAR;    tables[2].col_meta[5] = 300;
    tables[2].col_types[6] = MYSQL_TYPE_BLOB;       tables[2].col_meta[6] = 1;
    tables[2].col_types[7] = MYSQL_TYPE_LONGLONG;
    tables[2].null_bitmap[0] = 0x60;
}

static void build_rows(const TableMapDef *tables, RowRecord *rows, size_t num_rows) {
    uint64_t rng = 0x9182736455667788ULL;
    size_t rows_per_tbl = num_rows / 3;
    for (size_t i = 0; i < num_rows; i++) {
        size_t ti = i / rows_per_tbl;
        if (ti > 2) ti = 2;
        const TableMapDef *t = &tables[ti];
        RowRecord *r = &rows[i];
        memset(r, 0, sizeof(*r));

        uint8_t pmask = (uint8_t)((1U << t->col_count) - 1U);
        r->present_bitmap[0] = pmask;
        r->present_bitmap[1] = 0;
        /* Sparse NULLs on nullable columns */
        if ((i % 5) == 0) r->null_bitmap[0] |= 0x08;
        if ((i % 7) == 0 && t->col_count >= 7) r->null_bitmap[0] |= 0x40;

        for (uint8_t c = 0; c < t->col_count; c++) {
            uint64_t v = glorp_splitmix64(&rng);
            uint8_t ty = t->col_types[c];
            if (ty == MYSQL_TYPE_TINY || ty == MYSQL_TYPE_SHORT ||
                ty == MYSQL_TYPE_LONG || ty == MYSQL_TYPE_LONGLONG) {
                r->col_i64[c] = (int64_t)v;
            } else if (ty == MYSQL_TYPE_TIMESTAMP2 || ty == MYSQL_TYPE_DATETIME2) {
                r->col_ts_sec[c] = 1734500000U + (uint32_t)(v & 0xFFFFFU);
                r->col_ts_usec[c] = (uint32_t)(v % 1000000ULL);
            } else {
                uint16_t slen = (uint16_t)(12 + (v % 48));
                r->str_len[c] = slen;
                for (uint16_t k = 0; k < slen; k++) {
                    r->str_buf[c][k] = (uint8_t)('a' + ((v >> (k & 31)) + k) % 26);
                }
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    TableMapDef *tables = (TableMapDef *)glorp_calloc(3, sizeof(TableMapDef));
    RowRecord *rows = (RowRecord *)glorp_calloc(96, sizeof(RowRecord));
    uint8_t *stream = (uint8_t *)glorp_malloc(256 * 1024);
    if (!tables || !rows || !stream) return 0xDEAD0001ULL;

    init_tables(tables);
    build_rows(tables, rows, 96);

    size_t wire_len = binlog_encode_stream(stream, 256 * 1024, 4242U, tables, 3, rows, 96);
    if (wire_len == 0) return 0xDEAD0002ULL;

    BinlogDecodeStats stats;
    if (!binlog_decode_stream(stream, wire_len, &stats)) return 0xDEAD0003ULL;
    if (stats.rows_decoded != 96 || stats.crc_fail != 0) return 0xDEAD0004ULL;

    /* Also exercise lenenc_int boundary round-trips (1, 3, 4, 9 bytes) */
    const uint64_t boundary_vals[6] = { 0ULL, 250ULL, 251ULL, 65535ULL, 65536ULL, 0x0102030405060708ULL };
    uint8_t le_tmp[64];
    size_t le_pos = 0;
    for (int i = 0; i < 6; i++) {
        le_pos += write_lenenc_int(le_tmp + le_pos, boundary_vals[i]);
    }
    BinlogReader lr = { le_tmp, le_pos, 0 };
    uint64_t le_acc = stats.digest;
    for (int i = 0; i < 6; i++) {
        uint64_t dec = 0;
        if (!read_lenenc_int(&lr, &dec) || dec != boundary_vals[i]) return 0xDEAD0005ULL;
        le_acc = glorp_fnv1a64_u64(le_acc, dec);
    }

    le_acc = glorp_fnv1a64_u64(le_acc, (uint64_t)wire_len);
    le_acc = glorp_fnv1a64_u64(le_acc, ((uint64_t)stats.events_parsed << 32) | stats.null_fields);
    return le_acc;
}
