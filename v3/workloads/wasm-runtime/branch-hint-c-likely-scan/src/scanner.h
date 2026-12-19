#ifndef BRANCH_HINT_SCANNER_H
#define BRANCH_HINT_SCANNER_H

#include <stdint.h>
#include <stddef.h>

#define likely(x)   __builtin_expect(!!(x), 1)
#define unlikely(x) __builtin_expect(!!(x), 0)

typedef struct {
  uint32_t ascii_count;
  uint32_t multibyte_count;
  uint32_t invalid_count;
  uint64_t codepoint_hash;
} Utf8ScanResult;

typedef struct {
  uint32_t fast_1byte;
  uint32_t multi_byte;
  uint32_t overflow_errors;
  uint64_t value_hash;
} VarintScanResult;

Utf8ScanResult c23_scan_utf8(const uint8_t *buf, size_t len);
VarintScanResult c23_scan_varints(const uint8_t *buf, size_t len);

/* Branch-hinted Wasm 3.0 fast-path helpers from branch_hints.wat */
extern uint32_t wat_hinted_ascii_prefix_len(const uint8_t *buf, uint32_t len);
extern uint32_t wat_hinted_fast_varint_sum(const uint8_t *buf, uint32_t len);
extern uint32_t wat_extconst_seed(void);

#endif
