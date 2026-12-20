#include "lzjb.h"

static inline uint32_t lzjb_hash(const uint8_t *p) {
    uint32_t h = ((uint32_t)p[0] << 16) + ((uint32_t)p[1] << 8) + (uint32_t)p[2];
    h += h >> 9;
    h += h >> 5;
    return h & (LZJB_LEMPEL_SIZE - 1u);
}

size_t lzjb_compress(
    lzjb_stats_t *stats,
    const uint8_t *src,
    uint8_t *dst,
    size_t s_len,
    size_t d_len
) {
    for (uint32_t i = 0; i < LZJB_LEMPEL_SIZE; ++i) {
        stats->lempel[i] = 0u;
    }

    size_t s_pos = 0;
    size_t d_pos = 0;

    while (s_pos < s_len) {
        /* Reserve 64-byte bitmap header for up to 512 tokens */
        if (d_pos + LZJB_BITMAP_BYTES >= d_len) {
            goto incompressible;
        }

        uint8_t *bitmap = dst + d_pos;
        for (uint32_t i = 0; i < LZJB_BITMAP_BYTES; ++i) {
            bitmap[i] = 0u;
        }
        d_pos += LZJB_BITMAP_BYTES;

        uint32_t tok = 0;
        while (tok < LZJB_CHUNK_TOKENS && s_pos < s_len) {
            if (d_pos + 2u >= d_len) {
                goto incompressible;
            }

            if (s_pos + LZJB_MATCH_MIN <= s_len) {
                uint32_t h = lzjb_hash(src + s_pos);
                uint32_t ref = (uint32_t)stats->lempel[h];
                stats->lempel[h] = (uint16_t)s_pos;

                uint32_t offset = (uint32_t)(s_pos - ref);
                if (offset > 0u && offset <= LZJB_OFFSET_MASK &&
                    src[ref] == src[s_pos] &&
                    src[ref + 1u] == src[s_pos + 1u] &&
                    src[ref + 2u] == src[s_pos + 2u]) {

                    /* Compute match length up to 66 bytes (supports overlapping RLE) */
                    size_t max_m = s_len - s_pos;
                    if (max_m > LZJB_MATCH_MAX) {
                        max_m = LZJB_MATCH_MAX;
                    }
                    uint32_t mlen = LZJB_MATCH_MIN;
                    while (mlen < max_m && src[ref + mlen] == src[s_pos + mlen]) {
                        mlen++;
                    }

                    /* Mark match bit in 64-byte bitmap */
                    bitmap[tok >> 3] |= (uint8_t)(1u << (tok & 7u));

                    /* Encode 6-bit (mlen - 3) and 10-bit offset */
                    uint32_t len_code = mlen - LZJB_MATCH_MIN; /* 0..63 */
                    dst[d_pos++] = (uint8_t)((len_code << 2) | (offset >> 8));
                    dst[d_pos++] = (uint8_t)(offset & 0xFFu);

                    stats->match_count++;
                    if (mlen == LZJB_MATCH_MAX) {
                        stats->max_len_matches++;
                    }

                    s_pos += mlen;
                    tok++;
                    continue;
                }
            }

            /* Literal byte (bitmap bit remains 0) */
            dst[d_pos++] = src[s_pos++];
            stats->literal_count++;
            tok++;
        }
    }

    if (d_pos >= s_len) {
        goto incompressible;
    }
    return d_pos;

incompressible:
    stats->incompressible_fallbacks++;
    if (d_len < s_len) {
        return 0;
    }
    for (size_t i = 0; i < s_len; ++i) {
        dst[i] = src[i];
    }
    return s_len;
}

int lzjb_decompress(
    const uint8_t *src,
    uint8_t *dst,
    size_t s_len,
    size_t d_len
) {
    /* Uncompressed fallback when compressed length equals block size */
    if (s_len == d_len) {
        for (size_t i = 0; i < d_len; ++i) {
            dst[i] = src[i];
        }
        return 0;
    }

    size_t s_pos = 0;
    size_t d_pos = 0;

    while (d_pos < d_len) {
        if (s_pos + LZJB_BITMAP_BYTES > s_len) {
            return -1;
        }
        const uint8_t *bitmap = src + s_pos;
        s_pos += LZJB_BITMAP_BYTES;

        for (uint32_t tok = 0; tok < LZJB_CHUNK_TOKENS && d_pos < d_len; ++tok) {
            uint8_t is_match = (uint8_t)((bitmap[tok >> 3] >> (tok & 7u)) & 1u);
            if (is_match) {
                if (s_pos + 2u > s_len) {
                    return -1;
                }
                uint8_t hi = src[s_pos++];
                uint8_t lo = src[s_pos++];
                uint32_t mlen = ((uint32_t)(hi >> 2)) + LZJB_MATCH_MIN;
                uint32_t offset = (((uint32_t)(hi & 0x03u)) << 8) | (uint32_t)lo;
                if (offset == 0u || offset > d_pos || d_pos + mlen > d_len) {
                    return -1;
                }
                size_t cpy = d_pos - offset;
                for (uint32_t k = 0; k < mlen; ++k) {
                    dst[d_pos++] = dst[cpy + k];
                }
            } else {
                if (s_pos >= s_len) {
                    return -1;
                }
                dst[d_pos++] = src[s_pos++];
            }
        }
    }

    return (s_pos == s_len) ? 0 : -1;
}
