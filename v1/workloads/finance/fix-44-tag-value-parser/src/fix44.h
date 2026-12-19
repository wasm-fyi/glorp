#ifndef FIX44_H
#define FIX44_H

#include "glorp_shim.h"
#include <string.h>

#define FIX_SOH 0x01
#define FIX_MAX_TAGS 128
#define FIX_MAX_PARTIES 16
#define FIX_MAX_PARTY_SUBS 8
#define FIX_MAX_MD_ENTRIES 16
#define FIX_STREAM_CAP 8192

typedef enum {
    FIX_OK = 0,
    FIX_INCOMPLETE = 1,
    FIX_ERR_BEGIN_STRING = -1,
    FIX_ERR_BODY_LENGTH = -2,
    FIX_ERR_CHECKSUM = -3,
    FIX_ERR_SYNTAX = -4,
    FIX_ERR_GROUP_COUNT = -5,
    FIX_ERR_MISSING_TAG = -6
} FixStatus;

typedef struct {
    uint32_t tag;
    uint16_t val_off;
    uint16_t val_len;
} FixTagField;

typedef struct {
    uint32_t party_id_hash;
    uint8_t  party_id_source;
    uint32_t party_role;
    uint32_t num_subs;
    uint32_t sub_type[FIX_MAX_PARTY_SUBS];
    uint32_t sub_id_hash[FIX_MAX_PARTY_SUBS];
} FixPartyEntry;

typedef struct {
    uint8_t  entry_type;   // '0'=Bid, '1'=Offer, '2'=Trade
    uint8_t  update_action; // '0'=New, '1'=Change, '2'=Delete
    int64_t  price_fp;     // fixed-point 1e-6
    int64_t  size_fp;      // fixed-point 1e-4
    uint32_t entry_pos_no;
} FixMdEntry;

typedef struct {
    uint8_t  msg_type;
    uint32_t seq_num;
    uint32_t body_length;
    uint8_t  checksum;
    uint32_t num_tags;
    FixTagField tags[FIX_MAX_TAGS];

    uint32_t symbol_hash;
    uint8_t  side;
    int64_t  price_fp;
    int64_t  qty_fp;
    int64_t  cum_qty_fp;

    uint32_t num_parties;
    FixPartyEntry parties[FIX_MAX_PARTIES];

    uint32_t num_md_entries;
    FixMdEntry md_entries[FIX_MAX_MD_ENTRIES];
} FixParsedMsg;

typedef struct {
    uint8_t *buf;
    size_t   len;
    size_t   cap;
} FixStream;

FixStatus fix_parse_frame(const uint8_t *frame, size_t len, FixParsedMsg *out);
FixStatus fix_stream_feed(FixStream *s, const uint8_t *chunk, size_t chunk_len,
                          FixParsedMsg *out_msgs, size_t max_msgs,
                          size_t *out_ok, size_t *out_err);

size_t fix_build_new_order(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed);
size_t fix_build_exec_report(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed);
size_t fix_build_md_snapshot(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed);
size_t fix_build_trade_capture(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed);

#endif
