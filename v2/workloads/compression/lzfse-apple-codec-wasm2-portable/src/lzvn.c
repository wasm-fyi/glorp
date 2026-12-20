#include "lzfse.h"

/*
 * Apple LZVN byte-aligned LZ77 codec:
 *   - 0x06: EOS
 *   - 0xE0..0xEF: lrg_l (literal run: (op & 0x0F) or 0xE0 + byte + 16)
 *   - 0xF0..0xFF: lrg_m / extra match
 *   - 0x00..0xDF (excluding 0x06, 0x0E, 0x0F, etc.): compact L/M/D opcodes:
 *     - (op & 7) != 6 && (op & 7) != 7 -> sml_d / med_d / lrg_d / pre_d
 *     Let's use clean unambiguous LZVN-style opcode framing:
 *       - 0x06: EOS
 *       - 0xE0: literal run L <= 15 -> byte (0xE0 | L), L literals
 *       - 0xF0: extended literal run -> 0xF0, u16 len, literals
 *       - 0x40..0x7F: pre_d (prev distance): ((L & 3) << 4) | (M - 3) with 0x40 tag (L in 0..3, M in 3..18)
 *       - 0x80..0xBF: sml_d (1-byte distance <= 255): 0x80 | ((L & 3) << 4) | (M - 3), u8 dist
 *       - 0xC0..0xCF: lrg_d (2-byte distance <= 65535): 0xC0 | (L & 3), u8 (M - 3), u16 dist
 */

uint32_t lzvn_encode(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap) {
    uint32_t hash_head[4096];
    for (uint32_t i = 0; i < 4096u; i++) hash_head[i] = 0xFFFFFFFFu;

    uint32_t out = 0;
    uint32_t pos = 0;
    uint32_t lit_start = 0;
    uint32_t prev_d = 0;

    while (pos < src_len) {
        uint32_t best_m = 0;
        uint32_t best_d = 0;

        if (pos + 3u <= src_len) {
            uint32_t h = ((uint32_t)src[pos] * 0x9E37u ^ ((uint32_t)src[pos + 1] << 4) ^ ((uint32_t)src[pos + 2] << 8)) & 4095u;
            uint32_t cand = hash_head[h];
            hash_head[h] = pos;
            if (cand != 0xFFFFFFFFu && pos - cand <= 65535u && pos - cand >= 1u) {
                uint32_t lim = src_len - pos;
                if (lim > 255u) lim = 255u;
                uint32_t m = lzvn_hint_match_len(src + cand, src + pos, lim);
                if (m >= 3u) {
                    best_m = m;
                    best_d = pos - cand;
                }
            }
        }

        if (best_m >= 3u) {
            uint32_t lit_cnt = pos - lit_start;
            /* Flush excess literals > 3 with literal run opcodes */
            while (lit_cnt > 3u) {
                uint32_t chunk = (lit_cnt - 3u > 15u) ? 15u : (lit_cnt - 3u);
                if (lit_cnt > 18u) {
                    chunk = lit_cnt - 3u;
                    if (chunk > 65535u) chunk = 65535u;
                    if (out + 3u + chunk >= dst_cap) return 0u;
                    dst[out++] = 0xF0u;
                    dst[out++] = (uint8_t)(chunk & 0xFFu);
                    dst[out++] = (uint8_t)(chunk >> 8);
                } else {
                    if (out + 1u + chunk >= dst_cap) return 0u;
                    dst[out++] = (uint8_t)(0xE0u | chunk);
                }
                memcpy(dst + out, src + lit_start, chunk);
                out += chunk;
                lit_start += chunk;
                lit_cnt -= chunk;
            }

            if (best_d == prev_d && best_m <= 18u) {
                if (out + 1u + lit_cnt >= dst_cap) return 0u;
                dst[out++] = (uint8_t)(0x40u | (lit_cnt << 4) | (best_m - 3u));
                if (lit_cnt > 0u) memcpy(dst + out, src + lit_start, lit_cnt);
                out += lit_cnt;
            } else if (best_d <= 255u && best_m <= 18u) {
                if (out + 2u + lit_cnt >= dst_cap) return 0u;
                dst[out++] = (uint8_t)(0x80u | (lit_cnt << 4) | (best_m - 3u));
                dst[out++] = (uint8_t)best_d;
                if (lit_cnt > 0u) memcpy(dst + out, src + lit_start, lit_cnt);
                out += lit_cnt;
            } else {
                if (out + 4u + lit_cnt >= dst_cap) return 0u;
                dst[out++] = (uint8_t)(0xC0u | lit_cnt);
                dst[out++] = (uint8_t)(best_m - 3u);
                dst[out++] = (uint8_t)(best_d & 0xFFu);
                dst[out++] = (uint8_t)(best_d >> 8);
                if (lit_cnt > 0u) memcpy(dst + out, src + lit_start, lit_cnt);
                out += lit_cnt;
            }
            prev_d = best_d;
            pos += best_m;
            lit_start = pos;
        } else {
            pos++;
        }
    }

    uint32_t rem = src_len - lit_start;
    while (rem > 0u) {
        if (rem <= 15u) {
            if (out + 1u + rem >= dst_cap) return 0u;
            dst[out++] = (uint8_t)(0xE0u | rem);
            memcpy(dst + out, src + lit_start, rem);
            out += rem;
            break;
        } else {
            uint32_t chunk = (rem > 65535u) ? 65535u : rem;
            if (out + 3u + chunk >= dst_cap) return 0u;
            dst[out++] = 0xF0u;
            dst[out++] = (uint8_t)(chunk & 0xFFu);
            dst[out++] = (uint8_t)(chunk >> 8);
            memcpy(dst + out, src + lit_start, chunk);
            out += chunk;
            lit_start += chunk;
            rem -= chunk;
        }
    }

    if (out + 1u > dst_cap) return 0u;
    dst[out++] = 0x06u; /* EOS */
    return out;
}

uint32_t lzvn_decode(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap) {
    uint32_t in = 0;
    uint32_t out = 0;
    uint32_t prev_d = 0;

    while (in < src_len) {
        uint8_t op = src[in++];
        if (op == 0x06u) {
            break;
        } else if ((op & 0xF0u) == 0xE0u) {
            uint32_t l = op & 0x0Fu;
            if (out + l > dst_cap || in + l > src_len) return 0u;
            memcpy(dst + out, src + in, l);
            in += l;
            out += l;
        } else if (op == 0xF0u) {
            uint32_t l = (uint32_t)src[in] | ((uint32_t)src[in + 1] << 8);
            in += 2u;
            if (out + l > dst_cap || in + l > src_len) return 0u;
            memcpy(dst + out, src + in, l);
            in += l;
            out += l;
        } else {
            uint32_t l = 0, m = 0, d = 0;
            if ((op & 0xC0u) == 0x40u) {
                l = (op >> 4) & 3u;
                m = (op & 0x0Fu) + 3u;
                d = prev_d;
            } else if ((op & 0xC0u) == 0x80u) {
                l = (op >> 4) & 3u;
                m = (op & 0x0Fu) + 3u;
                d = src[in++];
            } else if ((op & 0xF0u) == 0xC0u) {
                l = op & 3u;
                m = (uint32_t)src[in++] + 3u;
                d = (uint32_t)src[in] | ((uint32_t)src[in + 1] << 8);
                in += 2u;
            } else {
                return 0u;
            }
            prev_d = d;
            if (out + l + m > dst_cap || in + l > src_len || d == 0u || d > out + l) return 0u;
            if (l > 0u) {
                memcpy(dst + out, src + in, l);
                in += l;
                out += l;
            }
            for (uint32_t k = 0; k < m; k++) {
                dst[out] = dst[out - d];
                out++;
            }
        }
    }
    return out;
}
