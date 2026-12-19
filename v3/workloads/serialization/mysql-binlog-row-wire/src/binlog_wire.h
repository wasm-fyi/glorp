#ifndef BINLOG_WIRE_H
#define BINLOG_WIRE_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

/* MySQL binlog v4 event types */
enum {
    BINLOG_FORMAT_DESCRIPTION_EVENT = 0x0F,
    BINLOG_ROTATE_EVENT             = 0x04,
    BINLOG_TABLE_MAP_EVENT          = 0x13,
    BINLOG_WRITE_ROWS_EVENT_V2      = 0x1E,
    BINLOG_UPDATE_ROWS_EVENT_V2     = 0x1F,
};

/* MySQL column wire types */
enum {
    MYSQL_TYPE_TINY       = 1,
    MYSQL_TYPE_SHORT      = 2,
    MYSQL_TYPE_LONG       = 3,
    MYSQL_TYPE_LONGLONG   = 8,
    MYSQL_TYPE_VARCHAR    = 15,
    MYSQL_TYPE_DATETIME2  = 18,
    MYSQL_TYPE_TIMESTAMP2 = 17,
    MYSQL_TYPE_BLOB       = 252,
};

#define BINLOG_HEADER_LEN 19u
#define BINLOG_CRC_LEN    4u
#define MAX_COLS          16u
#define MAX_ROWS_BATCH    128u

typedef struct {
    uint64_t table_id;
    uint16_t flags;
    char     db_name[32];
    char     tbl_name[32];
    uint8_t  col_count;
    uint8_t  col_types[MAX_COLS];
    uint16_t col_meta[MAX_COLS];
    uint8_t  null_bitmap[(MAX_COLS + 7) / 8];
} TableMapDef;

typedef struct {
    uint8_t  present_bitmap[2]; /* up to 16 columns */
    uint8_t  null_bitmap[2];
    int64_t  col_i64[MAX_COLS];
    uint32_t col_ts_sec[MAX_COLS];
    uint32_t col_ts_usec[MAX_COLS];
    uint8_t  str_buf[MAX_COLS][96];
    uint16_t str_len[MAX_COLS];
} RowRecord;

typedef struct {
    uint8_t *buf;
    size_t   cap;
    size_t   len;
} BinlogWriter;

typedef struct {
    const uint8_t *buf;
    size_t         len;
    size_t         pos;
} BinlogReader;

typedef struct {
    uint32_t events_parsed;
    uint32_t table_maps_parsed;
    uint32_t rows_decoded;
    uint32_t null_fields;
    uint32_t crc_ok;
    uint32_t crc_fail;
    uint64_t digest;
} BinlogDecodeStats;

/* Extended-const WAT imports */
extern uint32_t ext_binlog_magic_le(void);
extern uint32_t ext_event_overhead(void);
extern uint64_t ext_datetime2_bias(void);

/* Length-encoded integer helpers */
size_t write_lenenc_int(uint8_t *dst, uint64_t v);
bool   read_lenenc_int(BinlogReader *r, uint64_t *out);

/* Binlog framing & row event codec */
size_t binlog_encode_stream(uint8_t *out_buf, size_t out_cap, uint32_t server_id,
                            const TableMapDef *tables, size_t num_tables,
                            const RowRecord *rows, size_t num_rows);
bool   binlog_decode_stream(const uint8_t *in_buf, size_t in_len, BinlogDecodeStats *stats);

/* Relaxed SIMD column bitmap & row payload scanner */
uint64_t simd_fold_row_bitmaps(const uint8_t *present_bits, const uint8_t *null_bits,
                               const uint8_t *row_bytes, size_t row_len, uint32_t seed);
uint32_t simd_count_present_cols(const uint8_t *bitmap, size_t nbytes);

#endif
