#include "crle.h"
#include "xxhash.h"
#include <string.h>

size_t crle_encode_frame(const uint8_t *src, uint32_t src_len, uint8_t *out_buf, size_t out_cap) {
    if (out_cap < sizeof(CrleHeader)) return 0;

    uint8_t *payload = out_buf + sizeof(CrleHeader);
    size_t pay_cap = out_cap - sizeof(CrleHeader);
    size_t p_pos = 0;

    uint32_t i = 0;
    while (i < src_len) {
        /* Measure repeat run starting at i */
        uint32_t run = 1;
        while (i + run < src_len && run < 130u && src[i + run] == src[i]) {
            run++;
        }

        if (run >= 3u) {
            if (p_pos + 2u > pay_cap) return 0;
            payload[p_pos++] = (uint8_t)(0x80u | (run - 3u));
            payload[p_pos++] = src[i];
            i += run;
        } else {
            /* Collect literal run until next repeat run >= 3 or 128 bytes */
            uint32_t lit_start = i;
            uint32_t lit_len = 0;
            while (i < src_len && lit_len < 128u) {
                uint32_t ahead_run = 1;
                while (i + ahead_run < src_len && ahead_run < 3u && src[i + ahead_run] == src[i]) {
                    ahead_run++;
                }
                if (ahead_run >= 3u) break;
                i++;
                lit_len++;
            }
            if (p_pos + 1u + lit_len > pay_cap) return 0;
            payload[p_pos++] = (uint8_t)(lit_len - 1u);
            memcpy(payload + p_pos, src + lit_start, lit_len);
            p_pos += lit_len;
        }
    }

    CrleHeader hdr;
    hdr.magic = CRLE_MAGIC;
    hdr.raw_len = src_len;
    hdr.payload_len = (uint32_t)p_pos;
    hdr.xxh32 = XXH32(src, src_len, 0xC41E3201u);
    memcpy(out_buf, &hdr, sizeof(hdr));
    return sizeof(CrleHeader) + p_pos;
}
