#include "cbor_scanner.hpp"
#include "xxhash.h"
#include <string.h>
#include <wasm_simd128.h>

bool simd_validate_utf8(const uint8_t *data, size_t len) {
    size_t i = 0;
    const v128_t zero = wasm_i8x16_splat(0);
    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load(data + i);
        /* Fast-path: all 16 bytes are 7-bit ASCII (bit 7 == 0, i.e. signed >= 0) */
        if (!wasm_v128_any_true(wasm_i8x16_lt(chunk, zero))) {
            i += 16;
            continue;
        }
        /* Handle multi-byte UTF-8 within this window */
        size_t end = i + 16;
        while (i < end) {
            uint8_t b0 = data[i];
            if (b0 < 0x80) {
                i++;
            } else if ((b0 & 0xE0) == 0xC0) {
                if (i + 1 >= len) return false;
                uint8_t b1 = data[i + 1];
                if (b0 < 0xC2 || (b1 & 0xC0) != 0x80) return false;
                i += 2;
            } else if ((b0 & 0xF0) == 0xE0) {
                if (i + 2 >= len) return false;
                uint8_t b1 = data[i + 1];
                uint8_t b2 = data[i + 2];
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) return false;
                if (b0 == 0xE0 && b1 < 0xA0) return false;
                if (b0 == 0xED && b1 >= 0xA0) return false;
                i += 3;
            } else if ((b0 & 0xF8) == 0xF0) {
                if (i + 3 >= len) return false;
                uint8_t b1 = data[i + 1];
                uint8_t b2 = data[i + 2];
                uint8_t b3 = data[i + 3];
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) return false;
                if (b0 == 0xF0 && b1 < 0x90) return false;
                if (b0 == 0xF4 && b1 > 0x8F) return false;
                if (b0 > 0xF4) return false;
                i += 4;
            } else {
                return false;
            }
        }
    }
    while (i < len) {
        uint8_t b0 = data[i];
        if (b0 < 0x80) {
            i++;
        } else if ((b0 & 0xE0) == 0xC0) {
            if (i + 1 >= len) return false;
            uint8_t b1 = data[i + 1];
            if (b0 < 0xC2 || (b1 & 0xC0) != 0x80) return false;
            i += 2;
        } else if ((b0 & 0xF0) == 0xE0) {
            if (i + 2 >= len) return false;
            uint8_t b1 = data[i + 1], b2 = data[i + 2];
            if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) return false;
            if ((b0 == 0xE0 && b1 < 0xA0) || (b0 == 0xED && b1 >= 0xA0)) return false;
            i += 3;
        } else if ((b0 & 0xF8) == 0xF0) {
            if (i + 3 >= len) return false;
            uint8_t b1 = data[i + 1], b2 = data[i + 2], b3 = data[i + 3];
            if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) return false;
            if ((b0 == 0xF0 && b1 < 0x90) || (b0 == 0xF4 && b1 > 0x8F) || b0 > 0xF4) return false;
            i += 4;
        } else {
            return false;
        }
    }
    return true;
}

uint32_t simd_count_bstr_candidates(const uint8_t *data, size_t len) {
    uint32_t count = 0;
    size_t i = 0;
    const v128_t mask_major = wasm_i8x16_splat((int8_t)0xE0);
    const v128_t tag_bstr = wasm_i8x16_splat(0x40);
    const v128_t tag_tstr = wasm_i8x16_splat(0x60);
    while (i + 16 <= len) {
        v128_t v = wasm_v128_load(data + i);
        v128_t majors = wasm_v128_and(v, mask_major);
        uint32_t mb = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(majors, tag_bstr));
        uint32_t mt = (uint32_t)wasm_i8x16_bitmask(wasm_i8x16_eq(majors, tag_tstr));
        count += (uint32_t)__builtin_popcount(mb | mt);
        i += 16;
    }
    return count;
}

__attribute__((noinline))
CborHeaderMV cbor_read_header_mv(const uint8_t *buf, uint32_t len, uint32_t pos) {
    if (pos >= len) {
        return CborHeaderMV{0, 0, 0, pos, (uint32_t)CborStatus::UnexpectedEof};
    }
    uint8_t ib = buf[pos++];
    uint32_t major = (uint32_t)(ib >> 5);
    uint32_t ai = (uint32_t)(ib & 0x1F);
    uint64_t arg = 0;

    if (ai < 24) {
        arg = ai;
    } else if (ai == 24) {
        if (pos + 1 > len) return CborHeaderMV{major, ai, 0, pos, (uint32_t)CborStatus::UnexpectedEof};
        arg = buf[pos++];
    } else if (ai == 25) {
        if (pos + 2 > len) return CborHeaderMV{major, ai, 0, pos, (uint32_t)CborStatus::UnexpectedEof};
        arg = ((uint64_t)buf[pos] << 8) | (uint64_t)buf[pos + 1];
        pos += 2;
    } else if (ai == 26) {
        if (pos + 4 > len) return CborHeaderMV{major, ai, 0, pos, (uint32_t)CborStatus::UnexpectedEof};
        arg = ((uint64_t)buf[pos] << 24) | ((uint64_t)buf[pos + 1] << 16) |
              ((uint64_t)buf[pos + 2] << 8) | (uint64_t)buf[pos + 3];
        pos += 4;
    } else if (ai == 27) {
        if (pos + 8 > len) return CborHeaderMV{major, ai, 0, pos, (uint32_t)CborStatus::UnexpectedEof};
        arg = ((uint64_t)buf[pos] << 56) | ((uint64_t)buf[pos + 1] << 48) |
              ((uint64_t)buf[pos + 2] << 40) | ((uint64_t)buf[pos + 3] << 32) |
              ((uint64_t)buf[pos + 4] << 24) | ((uint64_t)buf[pos + 5] << 16) |
              ((uint64_t)buf[pos + 6] << 8) | (uint64_t)buf[pos + 7];
        pos += 8;
    } else if (ai >= 28 && ai <= 30) {
        return CborHeaderMV{major, ai, 0, pos, (uint32_t)CborStatus::ReservedAdditionalInfo};
    }

    return CborHeaderMV{major, ai, arg, pos, (uint32_t)CborStatus::Ok};
}

namespace {

enum class FrameKind : uint8_t {
    DefArray = 1,
    DefMap = 2,
    IndefArray = 3,
    IndefMap = 4,
};

struct StackFrame {
    FrameKind kind;
    uint64_t remaining; /* for definite array/map (map stores 2*pairs) */
};

__attribute__((noinline))
CborSpanMV next_bstr_or_item_mv(
    const uint8_t *buf,
    uint32_t len,
    uint32_t pos,
    StackFrame *stack,
    uint32_t &depth,
    CborScanStats &stats
) {
    CborHeaderMV hdr = cbor_read_header_mv(buf, len, pos);
    if (hdr.status != (uint32_t)CborStatus::Ok) {
        return CborSpanMV{hdr.status, hdr.next_pos, 0, 0};
    }
    pos = hdr.next_pos;

    if (hdr.major == 7 && hdr.ai == 31) {
        if (depth == 0) {
            return CborSpanMV{(uint32_t)CborStatus::UnexpectedBreak, pos, 0, 0};
        }
        StackFrame &top = stack[depth - 1];
        if (top.kind == FrameKind::IndefArray) {
            depth--;
            return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
        }
        if (top.kind == FrameKind::IndefMap) {
            if ((top.remaining & 1u) != 0) {
                return CborSpanMV{(uint32_t)CborStatus::OddMapElements, pos, 0, 0};
            }
            depth--;
            return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
        }
        return CborSpanMV{(uint32_t)CborStatus::UnexpectedBreak, pos, 0, 0};
    }

    stats.item_count++;

    if (hdr.major == 0 || hdr.major == 1) {
        if (hdr.ai == 31) return CborSpanMV{(uint32_t)CborStatus::InvalidIndefinite, pos, 0, 0};
        return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
    }

    if (hdr.major == 6) {
        if (hdr.ai == 31) return CborSpanMV{(uint32_t)CborStatus::InvalidIndefinite, pos, 0, 0};
        /* Tag wraps the next item; tail-recurse iteratively via stack? Tag doesn't consume parent count */
        if (depth >= 64) return CborSpanMV{(uint32_t)CborStatus::DepthExceeded, pos, 0, 0};
        /* Validate tagged inner item inline */
        return next_bstr_or_item_mv(buf, len, pos, stack, depth, stats);
    }

    if (hdr.major == 7) {
        return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
    }

    if (hdr.major == 2 || hdr.major == 3) {
        if (hdr.ai == 31) {
            /* Indefinite byte/text string: sequence of definite chunks of same major type */
            uint32_t chunk_start_pos = pos;
            (void)chunk_start_pos;
            while (true) {
                if (pos >= len) return CborSpanMV{(uint32_t)CborStatus::UnexpectedEof, pos, 0, 0};
                if (buf[pos] == 0xFF) {
                    pos++;
                    break;
                }
                CborHeaderMV ch = cbor_read_header_mv(buf, len, pos);
                if (ch.status != (uint32_t)CborStatus::Ok) {
                    return CborSpanMV{ch.status, ch.next_pos, 0, 0};
                }
                if (ch.major != hdr.major || ch.ai == 31) {
                    return CborSpanMV{(uint32_t)CborStatus::InvalidIndefinite, ch.next_pos, 0, 0};
                }
                if (ch.arg > (uint64_t)(len - ch.next_pos)) {
                    return CborSpanMV{(uint32_t)CborStatus::UnexpectedEof, ch.next_pos, 0, 0};
                }
                uint32_t slen = (uint32_t)ch.arg;
                if (hdr.major == 3) {
                    stats.tstr_count++;
                    if (!simd_validate_utf8(buf + ch.next_pos, slen)) {
                        return CborSpanMV{(uint32_t)CborStatus::InvalidUtf8, ch.next_pos, 0, 0};
                    }
                } else {
                    stats.bstr_count++;
                    stats.bstr_xxh64 ^= XXH64(buf + ch.next_pos, slen, 0x9E3779B97F4A7C15ULL);
                }
                pos = ch.next_pos + slen;
            }
            return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
        }

        if (hdr.arg > (uint64_t)(len - pos)) {
            return CborSpanMV{(uint32_t)CborStatus::UnexpectedEof, pos, 0, 0};
        }
        uint32_t slen = (uint32_t)hdr.arg;
        uint32_t soff = pos;
        pos += slen;
        if (hdr.major == 3) {
            stats.tstr_count++;
            if (!simd_validate_utf8(buf + soff, slen)) {
                return CborSpanMV{(uint32_t)CborStatus::InvalidUtf8, soff, 0, 0};
            }
            return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
        } else {
            stats.bstr_count++;
            return CborSpanMV{(uint32_t)CborStatus::Ok, pos, soff, slen};
        }
    }

    /* Major 4 (Array) or Major 5 (Map) */
    if (depth >= 64) {
        return CborSpanMV{(uint32_t)CborStatus::DepthExceeded, pos, 0, 0};
    }
    if (hdr.ai == 31) {
        stack[depth++] = StackFrame{
            hdr.major == 4 ? FrameKind::IndefArray : FrameKind::IndefMap,
            0
        };
    } else {
        uint64_t items = hdr.major == 5 ? hdr.arg * 2ULL : hdr.arg;
        if (items > (uint64_t)(len - pos) && items > 0) {
            /* Impossible to hold more items than remaining bytes */
            return CborSpanMV{(uint32_t)CborStatus::UnexpectedEof, pos, 0, 0};
        }
        if (items > 0) {
            stack[depth++] = StackFrame{
                hdr.major == 4 ? FrameKind::DefArray : FrameKind::DefMap,
                items
            };
        }
    }
    if (depth > stats.max_depth) {
        stats.max_depth = depth;
    }
    return CborSpanMV{(uint32_t)CborStatus::Ok, pos, 0, 0};
}

} /* namespace */

CborScanStats cbor_validate_and_extract(const uint8_t *buf, uint32_t len, uint8_t *extract_buf, uint32_t extract_cap) {
    CborScanStats stats{};
    stats.status = CborStatus::Ok;
    stats.bstr_xxh64 = 14695981039346656037ULL;

    uint32_t pre_candidates = simd_count_bstr_candidates(buf, len);
    stats.bstr_xxh64 ^= pre_candidates;

    StackFrame stack[64];
    uint32_t depth = 0;
    uint32_t pos = 0;
    bool root_done = false;

    while (pos < len) {
        if (root_done) {
            stats.status = CborStatus::TrailingBytes;
            return stats;
        }
        uint32_t prev_depth = depth;
        CborSpanMV step = next_bstr_or_item_mv(buf, len, pos, stack, depth, stats);
        if (step.status != (uint32_t)CborStatus::Ok) {
            stats.status = (CborStatus)step.status;
            return stats;
        }
        pos = step.next_pos;

        if (step.slice_len > 0) {
            /* Bulk-memory extract of byte-string slice without building a DOM */
            if (stats.extracted_bytes + step.slice_len <= extract_cap) {
                __builtin_memcpy(extract_buf + stats.extracted_bytes, buf + step.slice_off, step.slice_len);
                stats.extracted_bytes += step.slice_len;
            }
            stats.bstr_xxh64 ^= XXH64(buf + step.slice_off, step.slice_len, step.slice_off);
            stats.bstr_xxh64 = (stats.bstr_xxh64 << 7) | (stats.bstr_xxh64 >> 57);
        }

        /* Pop completed definite containers when an element finishes */
        if (depth <= prev_depth) {
            /* Either a primitive/string finished, or an indefinite container closed */
            while (depth > 0) {
                StackFrame &top = stack[depth - 1];
                if (top.kind == FrameKind::IndefMap) {
                    top.remaining++;
                    break;
                } else if (top.kind == FrameKind::IndefArray) {
                    break;
                } else {
                    top.remaining--;
                    if (top.remaining == 0) {
                        depth--;
                    } else {
                        break;
                    }
                }
            }
            if (depth == 0) {
                root_done = true;
            }
        }
    }

    if (depth != 0 || !root_done) {
        stats.status = CborStatus::UnexpectedEof;
    }
    return stats;
}
