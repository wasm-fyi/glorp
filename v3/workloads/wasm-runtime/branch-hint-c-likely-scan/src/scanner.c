#include "scanner.h"
#include "glorp_shim.h"

Utf8ScanResult c23_scan_utf8(const uint8_t *buf, size_t len) {
  Utf8ScanResult res = {0, 0, 0, glorp_fnv1a64_init()};
  size_t i = 0;

  while (i < len) {
    uint8_t b0 = buf[i];
    if (likely(b0 < 0x80u)) {
      res.ascii_count++;
      res.codepoint_hash = glorp_fnv1a64_u64(res.codepoint_hash, b0);
      i++;
      continue;
    }

    // Cold multi-byte / error UTF-8 decoding path
    if (unlikely((b0 & 0xe0u) == 0xc0u)) {
      if (unlikely(i + 1u >= len)) {
        res.invalid_count++;
        break;
      }
      uint8_t b1 = buf[i + 1u];
      if (unlikely((b1 & 0xc0u) != 0x80u)) {
        res.invalid_count++;
        i++;
        continue;
      }
      uint32_t cp = ((uint32_t)(b0 & 0x1fu) << 6) | (uint32_t)(b1 & 0x3fu);
      if (unlikely(cp < 0x80u)) {
        res.invalid_count++;
        i += 2u;
        continue;
      }
      res.multibyte_count++;
      res.codepoint_hash = glorp_fnv1a64_u64(res.codepoint_hash, cp);
      i += 2u;
    } else if ((b0 & 0xf0u) == 0xe0u) {
      if (unlikely(i + 2u >= len)) {
        res.invalid_count++;
        break;
      }
      uint8_t b1 = buf[i + 1u];
      uint8_t b2 = buf[i + 2u];
      if (unlikely(((b1 & 0xc0u) != 0x80u) || ((b2 & 0xc0u) != 0x80u))) {
        res.invalid_count++;
        i++;
        continue;
      }
      uint32_t cp = ((uint32_t)(b0 & 0x0fu) << 12) | ((uint32_t)(b1 & 0x3fu) << 6) |
                    (uint32_t)(b2 & 0x3fu);
      if (unlikely(cp < 0x800u || (cp >= 0xd800u && cp <= 0xdfffu))) {
        res.invalid_count++;
        i += 3u;
        continue;
      }
      res.multibyte_count++;
      res.codepoint_hash = glorp_fnv1a64_u64(res.codepoint_hash, cp);
      i += 3u;
    } else if ((b0 & 0xf8u) == 0xf0u) {
      if (unlikely(i + 3u >= len)) {
        res.invalid_count++;
        break;
      }
      uint8_t b1 = buf[i + 1u];
      uint8_t b2 = buf[i + 2u];
      uint8_t b3 = buf[i + 3u];
      if (unlikely(((b1 & 0xc0u) != 0x80u) || ((b2 & 0xc0u) != 0x80u) ||
                   ((b3 & 0xc0u) != 0x80u))) {
        res.invalid_count++;
        i++;
        continue;
      }
      uint32_t cp = ((uint32_t)(b0 & 0x07u) << 18) | ((uint32_t)(b1 & 0x3fu) << 12) |
                    ((uint32_t)(b2 & 0x3fu) << 6) | (uint32_t)(b3 & 0x3fu);
      if (unlikely(cp < 0x10000u || cp > 0x10ffffu)) {
        res.invalid_count++;
        i += 4u;
        continue;
      }
      res.multibyte_count++;
      res.codepoint_hash = glorp_fnv1a64_u64(res.codepoint_hash, cp);
      i += 4u;
    } else {
      res.invalid_count++;
      i++;
    }
  }
  return res;
}

VarintScanResult c23_scan_varints(const uint8_t *buf, size_t len) {
  VarintScanResult res = {0, 0, 0, glorp_fnv1a64_init()};
  size_t i = 0;

  while (i < len) {
    uint8_t b0 = buf[i];
    if (likely((b0 & 0x80u) == 0u)) {
      res.fast_1byte++;
      res.value_hash = glorp_fnv1a64_u64(res.value_hash, b0);
      i++;
      continue;
    }

    // Cold multi-byte LEB128 varint decoding
    uint64_t val = (uint64_t)(b0 & 0x7fu);
    uint32_t shift = 7u;
    i++;
    bool done = false;
    while (likely(i < len)) {
      uint8_t bk = buf[i++];
      if (unlikely(shift >= 63u && (bk > 1u || (bk & 0x80u)))) {
        res.overflow_errors++;
        done = true;
        break;
      }
      val |= (uint64_t)(bk & 0x7fu) << shift;
      if ((bk & 0x80u) == 0u) {
        res.multi_byte++;
        // ZigZag decode + mix
        uint64_t zz = (val >> 1) ^ (0ULL - (val & 1ULL));
        res.value_hash = glorp_fnv1a64_u64(res.value_hash, zz);
        done = true;
        break;
      }
      shift += 7u;
    }
    if (unlikely(!done)) {
      res.overflow_errors++;
      break;
    }
  }
  return res;
}
