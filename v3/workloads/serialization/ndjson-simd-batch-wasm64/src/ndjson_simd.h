#ifndef NDJSON_SIMD_H
#define NDJSON_SIMD_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t offset;
    uint32_t len;
    uint16_t quote_count;
    uint16_t escape_count;
} ndjson_line_span_t;

typedef struct {
    uint32_t line_count;
    uint32_t max_line_len;
    uint64_t mask_checksum;
    uint8_t valid;
} ndjson_scan_result_t;

int ndjson_validate_single_line_simd(const uint8_t *line, size_t len);

int ndjson_batch_append_line(uint8_t *dst, size_t *pos, size_t cap,
                             const char *json_line, size_t line_len);

void ndjson_scan_simd128(const uint8_t *buf, size_t len,
                         ndjson_line_span_t *spans, size_t max_spans,
                         ndjson_scan_result_t *out);

#endif /* NDJSON_SIMD_H */
