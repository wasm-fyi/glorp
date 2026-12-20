#pragma once

#include "glorp_shim.h"
#include <string.h>

struct KvSpan {
    uint32_t key_off;
    uint32_t key_len;
    uint32_t val_off;
    uint32_t val_len;
    uint32_t line_no;
    uint8_t  has_val;
    uint8_t  quoted;
    uint8_t  unescaped;
    uint8_t  reserved;
};

struct LogfmtParser {
    KvSpan  *spans;
    uint32_t span_cap;
    uint32_t span_cnt;
    char    *unesc_buf;
    uint32_t unesc_cap;
    uint32_t unesc_len;
    uint32_t line_cnt;
    uint32_t simd_chunks;
    uint32_t errors;
};

void logfmt_init(LogfmtParser *p, uint32_t max_spans, uint32_t max_unesc);
void logfmt_parse(LogfmtParser *p, const char *buf, uint32_t len);
