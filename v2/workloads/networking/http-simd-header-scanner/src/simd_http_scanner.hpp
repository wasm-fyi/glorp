#pragma once
#include <stddef.h>
#include <stdint.h>

struct HttpHeaderSlice {
    uint32_t name_off;
    uint16_t name_len;
    uint32_t val_off;
    uint16_t val_len;
    uint64_t name_hash;
};

struct HttpScanResult {
    int32_t status;         // >0: bytes consumed to EOH, -1: syntax/ctl error, -2: partial
    uint32_t header_count;
    uint32_t first_line_len;
    uint32_t ctl_violations;
    uint64_t slice_digest;
};

// Scans an HTTP/1.x message using 16-byte SIMD128 comparisons and bit-mask iteration.
HttpScanResult simd_scan_http_message(const uint8_t *buf, size_t len,
                                      HttpHeaderSlice *out_headers,
                                      uint32_t max_headers);
