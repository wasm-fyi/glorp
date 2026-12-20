#pragma once
#include <stddef.h>
#include <stdint.h>

enum class CborStatus : uint32_t {
    Ok = 0,
    UnexpectedEof = 1,
    ReservedAdditionalInfo = 2,
    InvalidIndefinite = 3,
    UnexpectedBreak = 4,
    InvalidUtf8 = 5,
    DepthExceeded = 6,
    TrailingBytes = 7,
    OddMapElements = 8,
};

struct CborHeaderMV {
    uint32_t major;
    uint32_t ai;
    uint64_t arg;
    uint32_t next_pos;
    uint32_t status;
};

struct CborSpanMV {
    uint32_t status;
    uint32_t next_pos;
    uint32_t slice_off;
    uint32_t slice_len;
};

struct CborScanStats {
    CborStatus status;
    uint32_t item_count;
    uint32_t bstr_count;
    uint32_t tstr_count;
    uint32_t max_depth;
    uint32_t extracted_bytes;
    uint64_t bstr_xxh64;
};

bool simd_validate_utf8(const uint8_t *data, size_t len);
uint32_t simd_count_bstr_candidates(const uint8_t *data, size_t len);

CborHeaderMV cbor_read_header_mv(const uint8_t *buf, uint32_t len, uint32_t pos);
CborScanStats cbor_validate_and_extract(const uint8_t *buf, uint32_t len, uint8_t *extract_buf, uint32_t extract_cap);
