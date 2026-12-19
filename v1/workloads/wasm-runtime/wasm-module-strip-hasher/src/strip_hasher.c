#include "strip_hasher.h"
#include "sha256.h"
#include "glorp_shim.h"
#include <string.h>

static int read_leb_u32(const uint8_t *buf, size_t *pos, size_t end, uint32_t *out) {
    uint32_t r = 0;
    uint32_t shift = 0;
    for (int i = 0; i < 5; i++) {
        if (*pos >= end) return 0;
        uint8_t b = buf[(*pos)++];
        if (i == 4 && (b & 0xf0u) != 0) return 0;
        r |= (uint32_t)(b & 0x7fu) << shift;
        if ((b & 0x80u) == 0) {
            *out = r;
            return 1;
        }
        shift += 7;
    }
    return 0;
}

static size_t write_leb_u32(uint8_t *dst, uint32_t v) {
    size_t n = 0;
    do {
        uint8_t b = (uint8_t)(v & 0x7fu);
        v >>= 7;
        if (v != 0) b |= 0x80u;
        dst[n++] = b;
    } while (v != 0);
    return n;
}

int wasm_strip_and_hash(
    const uint8_t *in_wasm,
    size_t in_len,
    uint8_t *out_wasm,
    size_t out_cap,
    StripResult *res
) {
    memset(res, 0, sizeof(*res));
    if (!in_wasm || in_len < 8 || out_cap < 8) return 0;

    if (in_wasm[0] != 0x00u || in_wasm[1] != 0x61u || in_wasm[2] != 0x73u || in_wasm[3] != 0x6du) {
        return 0;
    }
    if (in_wasm[4] != 0x01u || in_wasm[5] != 0x00u || in_wasm[6] != 0x00u || in_wasm[7] != 0x00u) {
        return 0;
    }

    memcpy(out_wasm, in_wasm, 8);
    size_t out_pos = 8;
    size_t pos = 8;

    uint8_t last_known_id = 0;
    uint32_t seen_mask = 0;

    while (pos < in_len) {
        uint8_t sec_id = in_wasm[pos++];
        if (sec_id > 11u) return 0;

        uint32_t sec_len = 0;
        if (!read_leb_u32(in_wasm, &pos, in_len, &sec_len)) return 0;
        if (in_len - pos < sec_len) return 0;

        if (sec_id == 0u) {
            res->stripped_custom_sections++;
            res->stripped_custom_bytes += 1u + sec_len;
            pos += sec_len;
            continue;
        }

        if ((seen_mask & (1u << sec_id)) || sec_id < last_known_id) {
            return 0;
        }
        seen_mask |= (1u << sec_id);
        last_known_id = sec_id;

        uint8_t hdr[6];
        hdr[0] = sec_id;
        size_t hdr_len = 1u + write_leb_u32(hdr + 1, sec_len);
        if (out_pos + hdr_len + sec_len > out_cap) return 0;

        memcpy(out_wasm + out_pos, hdr, hdr_len);
        out_pos += hdr_len;
        if (sec_len > 0) {
            memcpy(out_wasm + out_pos, in_wasm + pos, sec_len);
            out_pos += sec_len;
        }
        pos += sec_len;
        res->kept_sections++;
    }

    res->out_len = out_pos;
    res->fnv64 = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), out_wasm, out_pos);
    sha256_oneshot(out_wasm, out_pos, res->sha256);
    res->ok = 1;
    return 1;
}
