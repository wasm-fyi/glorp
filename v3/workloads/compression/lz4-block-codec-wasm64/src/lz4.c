#include "lz4.h"

static inline uint32_t read_u32_le(const uint8_t *p) {
    return ((uint32_t)p[0]) |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static inline uint16_t read_u16_le(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0]) | ((uint16_t)p[1] << 8));
}

static inline void write_u16_le(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
}

static inline uint32_t lz4_hash4(uint32_t seq) {
    return (seq * 2654435761u) >> (32u - LZ4_HASH_LOG);
}

static uint8_t *emit_length(uint8_t *op, uint8_t *oend, uint32_t len) {
    while (len >= 255u) {
        if (op >= oend) return NULL;
        *op++ = 255u;
        len -= 255u;
    }
    if (op >= oend) return NULL;
    *op++ = (uint8_t)len;
    return op;
}

int32_t lz4_compress_block(
    lz4_state_t *state,
    const uint8_t *src,
    int32_t src_len,
    uint8_t *dst,
    int32_t dst_cap
) {
    if (!state || !src || !dst || src_len < 0 || dst_cap <= 0) {
        return -1;
    }
    if (src_len == 0) {
        return 0;
    }

    /* Reset 4096-entry hash table deterministically each block. */
    for (uint32_t i = 0; i < LZ4_HASH_SIZE; ++i) {
        state->hash_table[i] = 0;
    }

    const uint8_t *ip = src;
    const uint8_t *anchor = src;
    const uint8_t *const iend = src + src_len;
    const uint8_t *const mflimit = (src_len >= LZ4_MFLIMIT) ? (iend - LZ4_MFLIMIT) : src;
    const uint8_t *const matchlimit = (src_len >= LZ4_LAST_LITERALS) ? (iend - LZ4_LAST_LITERALS) : src;

    uint8_t *op = dst;
    uint8_t *const oend = dst + dst_cap;

    if (src_len < LZ4_MFLIMIT + 1) {
        goto last_literals;
    }

    /* Seed first position and advance by 1 so offset 0 is distinguishable if needed. */
    state->hash_table[lz4_hash4(read_u32_le(ip))] = 0;
    ip++;

    while (ip < mflimit) {
        const uint8_t *ref = NULL;
        uint32_t step = 1;
        uint32_t search_match_nb = 64u; /* acceleration = 1 (shift 6) */

        /* Find a 4-byte match using the hash table. */
        while (ip < mflimit) {
            uint32_t seq = read_u32_le(ip);
            uint32_t h = lz4_hash4(seq);
            uint32_t ref_idx = (uint32_t)state->hash_table[h];
            uint32_t cur_idx = (uint32_t)(ip - src);

            /* Store current position (clamped to 16-bit relative offset for blocks <= 64KiB). */
            state->hash_table[h] = (uint16_t)cur_idx;

            if (cur_idx > ref_idx && (cur_idx - ref_idx) <= LZ4_MAX_DISTANCE) {
                const uint8_t *cand = src + ref_idx;
                if (read_u32_le(cand) == seq) {
                    ref = cand;
                    break;
                }
            }

            ip += step;
            search_match_nb++;
            step = search_match_nb >> 6;
        }

        if (!ref) {
            break;
        }

        /* Extend match backwards while preceding bytes match and stay inside anchor/src. */
        while (ip > anchor && ref > src && ip[-1] == ref[-1]) {
            ip--;
            ref--;
        }

        /* Emit token + literal length + literals. */
        uint32_t lit_len = (uint32_t)(ip - anchor);
        if (op >= oend) return -2;
        uint8_t *token = op++;

        if (lit_len >= 15u) {
            *token = (uint8_t)(15u << 4);
            op = emit_length(op, oend, lit_len - 15u);
            if (!op) return -3;
        } else {
            *token = (uint8_t)(lit_len << 4);
        }

        if ((size_t)(oend - op) < lit_len) return -4;
        for (uint32_t i = 0; i < lit_len; ++i) {
            op[i] = anchor[i];
        }
        op += lit_len;

        /* Encode matches in a loop to catch adjacent matches without re-searching. */
        for (;;) {
            uint16_t offset = (uint16_t)(ip - ref);
            if ((size_t)(oend - op) < 2u) return -5;
            write_u16_le(op, offset);
            op += 2;

            ip += LZ4_MIN_MATCH;
            ref += LZ4_MIN_MATCH;

            /* Count remaining matching bytes up to matchlimit. */
            const uint8_t *match_start = ip;
            while (ip < matchlimit && *ip == *ref) {
                ip++;
                ref++;
            }
            uint32_t match_extra = (uint32_t)(ip - match_start);

            if (match_extra >= 15u) {
                *token |= 15u;
                op = emit_length(op, oend, match_extra - 15u);
                if (!op) return -6;
            } else {
                *token |= (uint8_t)match_extra;
            }

            anchor = ip;
            if (ip >= mflimit) {
                goto last_literals;
            }

            /* Fill hash table at ip - 2 for better compression density. */
            uint32_t prev_idx = (uint32_t)((ip - 2) - src);
            state->hash_table[lz4_hash4(read_u32_le(ip - 2))] = (uint16_t)prev_idx;

            /* Probe immediate next position for back-to-back match. */
            uint32_t cur_seq = read_u32_le(ip);
            uint32_t h = lz4_hash4(cur_seq);
            uint32_t cur_idx = (uint32_t)(ip - src);
            uint32_t ref_idx = (uint32_t)state->hash_table[h];
            state->hash_table[h] = (uint16_t)cur_idx;

            if (cur_idx > ref_idx && (cur_idx - ref_idx) <= LZ4_MAX_DISTANCE) {
                const uint8_t *cand = src + ref_idx;
                if (read_u32_le(cand) == cur_seq) {
                    ref = cand;
                    if (op >= oend) return -7;
                    token = op++;
                    *token = 0; /* 0 literals before this back-to-back match */
                    continue;
                }
            }

            ip += 2;
            break;
        }
    }

last_literals:
    {
        uint32_t last_run = (uint32_t)(iend - anchor);
        if (op >= oend) return -8;
        uint8_t *token = op++;
        if (last_run >= 15u) {
            *token = (uint8_t)(15u << 4);
            op = emit_length(op, oend, last_run - 15u);
            if (!op) return -9;
        } else {
            *token = (uint8_t)(last_run << 4);
        }
        if ((size_t)(oend - op) < last_run) return -10;
        for (uint32_t i = 0; i < last_run; ++i) {
            op[i] = anchor[i];
        }
        op += last_run;
    }

    return (int32_t)(op - dst);
}

int32_t lz4_decompress_block(
    const uint8_t *src,
    int32_t src_len,
    uint8_t *dst,
    int32_t dst_cap
) {
    if (!src || !dst || src_len < 0 || dst_cap < 0) {
        return -1;
    }
    if (src_len == 0) {
        return 0;
    }

    const uint8_t *ip = src;
    const uint8_t *const iend = src + src_len;
    uint8_t *op = dst;
    uint8_t *const oend = dst + dst_cap;

    while (ip < iend) {
        uint8_t token = *ip++;

        /* Decode literal length. */
        uint32_t lit_len = (uint32_t)(token >> 4);
        if (lit_len == 15u) {
            uint8_t s;
            do {
                if (ip >= iend) return -2;
                s = *ip++;
                lit_len += (uint32_t)s;
            } while (s == 255u);
        }

        if ((size_t)(iend - ip) < lit_len) return -3;
        if ((size_t)(oend - op) < lit_len) return -4;

        for (uint32_t i = 0; i < lit_len; ++i) {
            op[i] = ip[i];
        }
        ip += lit_len;
        op += lit_len;

        /* End-of-block occurs immediately after the final literal sequence. */
        if (ip >= iend) {
            break;
        }

        /* Decode 16-bit little-endian match offset. */
        if ((size_t)(iend - ip) < 2u) return -5;
        uint32_t offset = (uint32_t)read_u16_le(ip);
        ip += 2;

        if (offset == 0u || offset > (uint32_t)(op - dst)) {
            return -6;
        }

        /* Decode match length. */
        uint32_t match_len = (uint32_t)(token & 0x0Fu) + LZ4_MIN_MATCH;
        if ((token & 0x0Fu) == 15u) {
            uint8_t s;
            do {
                if (ip >= iend) return -7;
                s = *ip++;
                match_len += (uint32_t)s;
            } while (s == 255u);
        }

        if ((size_t)(oend - op) < match_len) return -8;

        /* Byte-by-byte copy handles overlapping matches (offset < match_len) cleanly. */
        const uint8_t *match = op - offset;
        for (uint32_t i = 0; i < match_len; ++i) {
            op[i] = match[i];
        }
        op += match_len;
    }

    return (int32_t)(op - dst);
}
