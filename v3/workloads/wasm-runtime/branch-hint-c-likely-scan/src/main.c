#include "scanner.h"
#include "glorp_shim.h"
#include "xxhash.h"

static size_t generate_utf8_corpus(uint8_t *out, size_t cap, uint64_t seed) {
  size_t pos = 0;
  uint64_t s = seed;
  while (pos + 8u < cap) {
    uint64_t r = glorp_splitmix64(&s);
    uint32_t kind = (uint32_t)(r & 31u);
    if (kind < 28u) {
      // ~87.5% ASCII fast path
      out[pos++] = (uint8_t)(0x20u + ((r >> 8) % 95u));
    } else if (kind == 28u) {
      // 2-byte UTF-8 (U+00A0..U+07FF)
      uint32_t cp = 0x00a0u + (uint32_t)((r >> 16) % 0x0700u);
      out[pos++] = (uint8_t)(0xc0u | (cp >> 6));
      out[pos++] = (uint8_t)(0x80u | (cp & 0x3fu));
    } else if (kind == 29u) {
      // 3-byte UTF-8 (U+2000..U+CFFF)
      uint32_t cp = 0x2000u + (uint32_t)((r >> 16) % 0xafffu);
      out[pos++] = (uint8_t)(0xe0u | (cp >> 12));
      out[pos++] = (uint8_t)(0x80u | ((cp >> 6) & 0x3fu));
      out[pos++] = (uint8_t)(0x80u | (cp & 0x3fu));
    } else if (kind == 30u) {
      // 4-byte UTF-8 (U+10000..U+10FFFF)
      uint32_t cp = 0x10000u + (uint32_t)((r >> 16) % 0x0f0000u);
      out[pos++] = (uint8_t)(0xf0u | (cp >> 18));
      out[pos++] = (uint8_t)(0x80u | ((cp >> 12) & 0x3fu));
      out[pos++] = (uint8_t)(0x80u | ((cp >> 6) & 0x3fu));
      out[pos++] = (uint8_t)(0x80u | (cp & 0x3fu));
    } else {
      // Rare invalid UTF-8 byte (cold path)
      out[pos++] = 0xf5u;
    }
  }
  return pos;
}

static size_t generate_varint_corpus(uint8_t *out, size_t cap, uint64_t seed) {
  size_t pos = 0;
  uint64_t s = seed;
  while (pos + 12u < cap) {
    uint64_t r = glorp_splitmix64(&s);
    uint32_t kind = (uint32_t)(r & 15u);
    if (kind < 14u) {
      // ~87.5% 1-byte varint fast path
      out[pos++] = (uint8_t)(r & 0x7fu);
    } else {
      // Cold multi-byte varint (2..5 bytes)
      uint64_t v = (r >> 8) & 0x0fffffffULL;
      do {
        uint8_t lo = (uint8_t)(v & 0x7fu);
        v >>= 7;
        out[pos++] = v ? (uint8_t)(lo | 0x80u) : lo;
      } while (v != 0);
    }
  }
  return pos;
}

uint64_t benchmark(void) {
  glorp_heap_reset();

  const size_t BUF_CAP = 32768u;
  uint8_t *utf8_buf = (uint8_t *)glorp_malloc(BUF_CAP);
  uint8_t *var_buf = (uint8_t *)glorp_malloc(BUF_CAP);

  uint64_t digest = glorp_fnv1a64_u64(glorp_fnv1a64_init(), wat_extconst_seed());

  for (uint32_t round = 0; round < 4u; round++) {
    uint64_t seed = 0x517cc1b727220a95ULL + round * 0x9e3779b97f4a7c15ULL;
    size_t ulen = generate_utf8_corpus(utf8_buf, BUF_CAP, seed);
    size_t vlen = generate_varint_corpus(var_buf, BUF_CAP, seed ^ 0xdeadbeefULL);

    // Ensure a deterministic ASCII prefix on round 0
    if (round == 0) {
      for (size_t k = 0; k < 64u; k++) utf8_buf[k] = (uint8_t)('A' + (k % 26u));
    }

    uint32_t prefix = wat_hinted_ascii_prefix_len(utf8_buf, (uint32_t)ulen);
    uint32_t fast_sum = wat_hinted_fast_varint_sum(var_buf, (uint32_t)vlen);

    Utf8ScanResult ur = c23_scan_utf8(utf8_buf, ulen);
    VarintScanResult vr = c23_scan_varints(var_buf, vlen);

    digest = glorp_fnv1a64_u64(digest, prefix);
    digest = glorp_fnv1a64_u64(digest, fast_sum);
    digest = glorp_fnv1a64_u64(digest, ur.ascii_count);
    digest = glorp_fnv1a64_u64(digest, ur.multibyte_count);
    digest = glorp_fnv1a64_u64(digest, ur.invalid_count);
    digest = glorp_fnv1a64_u64(digest, ur.codepoint_hash);
    digest = glorp_fnv1a64_u64(digest, vr.fast_1byte);
    digest = glorp_fnv1a64_u64(digest, vr.multi_byte);
    digest = glorp_fnv1a64_u64(digest, vr.overflow_errors);
    digest = glorp_fnv1a64_u64(digest, vr.value_hash);
    digest = glorp_fnv1a64_u64(digest, XXH64(utf8_buf, ulen, seed));
  }

  return digest;
}
