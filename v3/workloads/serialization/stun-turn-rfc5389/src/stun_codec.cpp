#include "stun_codec.hpp"
#include "glorp_shim.h"

#include <string.h>

extern "C" {
#include "zlib.h"
}

namespace {

static inline void write_be16(uint8_t *p, uint16_t v) {
    p[0] = static_cast<uint8_t>(v >> 8);
    p[1] = static_cast<uint8_t>(v & 0xffu);
}

static inline void write_be32(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xffu);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xffu);
    p[3] = static_cast<uint8_t>(v & 0xffu);
}

static inline uint16_t read_be16(const uint8_t *p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}

static inline uint32_t read_be32(const uint8_t *p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

static inline uint32_t rotl32(uint32_t x, int n) {
    return (x << n) | (x >> (32 - n));
}

// RFC 3174 SHA-1 for RFC 5389 MESSAGE-INTEGRITY (HMAC-SHA1)
static void sha1_compute(const uint8_t *data, size_t len, uint8_t out[20]) {
    uint32_t h0 = 0x67452301u;
    uint32_t h1 = 0xEFCDAB89u;
    uint32_t h2 = 0x98BADCFEu;
    uint32_t h3 = 0x10325476u;
    uint32_t h4 = 0xC3D2E1F0u;

    size_t padded_len = ((len + 9 + 63) / 64) * 64;
    uint8_t *buf = static_cast<uint8_t *>(glorp_malloc(padded_len));
    memset(buf, 0, padded_len);
    if (len > 0) memcpy(buf, data, len);
    buf[len] = 0x80u;
    uint64_t bit_len = static_cast<uint64_t>(len) * 8ULL;
    for (int i = 0; i < 8; ++i) {
        buf[padded_len - 1 - i] = static_cast<uint8_t>((bit_len >> (i * 8)) & 0xffu);
    }

    uint32_t w[80];
    for (size_t off = 0; off < padded_len; off += 64) {
        for (int i = 0; i < 16; ++i) {
            w[i] = read_be32(buf + off + i * 4);
        }
        for (int i = 16; i < 80; ++i) {
            w[i] = rotl32(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        uint32_t a = h0, b = h1, c = h2, d = h3, e = h4;
        for (int i = 0; i < 80; ++i) {
            uint32_t f, k;
            if (i < 20) {
                f = (b & c) | ((~b) & d);
                k = 0x5A827999u;
            } else if (i < 40) {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1u;
            } else if (i < 60) {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDCu;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6u;
            }
            uint32_t temp = rotl32(a, 5) + f + e + k + w[i];
            e = d;
            d = c;
            c = rotl32(b, 30);
            b = a;
            a = temp;
        }
        h0 += a; h1 += b; h2 += c; h3 += d; h4 += e;
    }
    write_be32(out + 0, h0);
    write_be32(out + 4, h1);
    write_be32(out + 8, h2);
    write_be32(out + 12, h3);
    write_be32(out + 16, h4);
    glorp_free(buf);
}

static void hmac_sha1(const uint8_t *key, size_t key_len, const uint8_t *msg, size_t msg_len, uint8_t out[20]) {
    uint8_t k0[64];
    memset(k0, 0, sizeof(k0));
    if (key_len > 64) {
        sha1_compute(key, key_len, k0);
    } else if (key_len > 0) {
        memcpy(k0, key, key_len);
    }

    uint8_t *inner = static_cast<uint8_t *>(glorp_malloc(64 + msg_len));
    for (int i = 0; i < 64; ++i) inner[i] = k0[i] ^ 0x36u;
    if (msg_len > 0) memcpy(inner + 64, msg, msg_len);
    uint8_t ih[20];
    sha1_compute(inner, 64 + msg_len, ih);
    glorp_free(inner);

    uint8_t outer[64 + 20];
    for (int i = 0; i < 64; ++i) outer[i] = k0[i] ^ 0x5cu;
    memcpy(outer + 64, ih, 20);
    sha1_compute(outer, sizeof(outer), out);
}

static size_t append_attr(uint8_t *buf, size_t pos, size_t cap, uint16_t type, const uint8_t *val, uint16_t len) {
    size_t padded = (static_cast<size_t>(len) + 3u) & ~3u;
    if (pos + 4 + padded > cap) return pos;
    write_be16(buf + pos, type);
    write_be16(buf + pos + 2, len);
    if (len > 0) memcpy(buf + pos + 4, val, len);
    for (size_t i = len; i < padded; ++i) buf[pos + 4 + i] = 0;
    return pos + 4 + padded;
}

static size_t append_xor_addr(uint8_t *buf, size_t pos, size_t cap, const StunXorAddr &xa, uint32_t magic, const uint8_t tx_id[12]) {
    uint8_t raw[20];
    uint16_t alen = (xa.family == 1) ? 8 : 20;
    raw[0] = 0;
    raw[1] = xa.family;
    uint16_t xport = xa.port ^ static_cast<uint16_t>(magic >> 16);
    write_be16(raw + 2, xport);

    uint8_t mask[16];
    write_be32(mask, magic);
    memcpy(mask + 4, tx_id, 12);

    size_t addr_bytes = (xa.family == 1) ? 4 : 16;
    for (size_t i = 0; i < addr_bytes; ++i) {
        raw[4 + i] = xa.addr[i] ^ mask[i];
    }
    return append_attr(buf, pos, cap, xa.attr_type, raw, alen);
}

} // namespace

size_t stun_encode_packet(const StunPacketSpec &spec, const uint8_t *hmac_key, size_t key_len, uint8_t *out, size_t cap) {
    if (cap < 20) return 0;
    write_be16(out + 0, spec.msg_type);
    write_be16(out + 2, 0);
    write_be32(out + 4, spec.magic_cookie);
    memcpy(out + 8, spec.tx_id, 12);

    size_t pos = 20;
    if (spec.username) {
        pos = append_attr(out, pos, cap, ATTR_USERNAME, reinterpret_cast<const uint8_t *>(spec.username), static_cast<uint16_t>(strlen(spec.username)));
    }
    if (spec.realm) {
        pos = append_attr(out, pos, cap, ATTR_REALM, reinterpret_cast<const uint8_t *>(spec.realm), static_cast<uint16_t>(strlen(spec.realm)));
    }
    if (spec.nonce) {
        pos = append_attr(out, pos, cap, ATTR_NONCE, reinterpret_cast<const uint8_t *>(spec.nonce), static_cast<uint16_t>(strlen(spec.nonce)));
    }
    if (spec.software) {
        pos = append_attr(out, pos, cap, ATTR_SOFTWARE, reinterpret_cast<const uint8_t *>(spec.software), static_cast<uint16_t>(strlen(spec.software)));
    }
    if (spec.error_code != 0 && spec.error_reason) {
        size_t rlen = strlen(spec.error_reason);
        uint8_t err_buf[128];
        if (4 + rlen <= sizeof(err_buf)) {
            err_buf[0] = 0;
            err_buf[1] = 0;
            err_buf[2] = static_cast<uint8_t>(spec.error_code / 100);
            err_buf[3] = static_cast<uint8_t>(spec.error_code % 100);
            memcpy(err_buf + 4, spec.error_reason, rlen);
            pos = append_attr(out, pos, cap, ATTR_ERROR_CODE, err_buf, static_cast<uint16_t>(4 + rlen));
        }
    }
    if (spec.has_xor_mapped) {
        pos = append_xor_addr(out, pos, cap, spec.xor_mapped, spec.magic_cookie, spec.tx_id);
    }
    if (spec.has_xor_relayed) {
        pos = append_xor_addr(out, pos, cap, spec.xor_relayed, spec.magic_cookie, spec.tx_id);
    }

    if (spec.include_integrity) {
        // RFC 5389 Section 15.4: length field temporarily includes MESSAGE-INTEGRITY (24 bytes), excludes FINGERPRINT
        write_be16(out + 2, static_cast<uint16_t>((pos - 20) + 24));
        uint8_t mac[20];
        hmac_sha1(hmac_key, key_len, out, pos, mac);
        pos = append_attr(out, pos, cap, ATTR_MESSAGE_INTEGRITY, mac, 20);
    }

    if (spec.include_fingerprint) {
        write_be16(out + 2, static_cast<uint16_t>((pos - 20) + 8));
        uint32_t c = static_cast<uint32_t>(crc32(0uL, out, static_cast<uInt>(pos)));
        uint32_t fp = c ^ STUN_FINGERPRINT_XOR;
        uint8_t fp_bytes[4];
        write_be32(fp_bytes, fp);
        pos = append_attr(out, pos, cap, ATTR_FINGERPRINT, fp_bytes, 4);
    } else {
        write_be16(out + 2, static_cast<uint16_t>(pos - 20));
    }

    return pos;
}

uint64_t stun_decode_and_verify(const uint8_t *pkt, size_t len, const uint8_t *hmac_key, size_t key_len) {
    stun_gc_reset();
    if (len < 20) {
        return stun_gc_verify_packet(STUN_MAGIC_COOKIE, 0, 0, 1, static_cast<int32_t>(len));
    }

    uint16_t msg_len = read_be16(pkt + 2);
    uint32_t magic = read_be32(pkt + 4);
    const uint8_t *tx_id = pkt + 8;

    if (20u + msg_len > len) {
        return stun_gc_verify_packet(static_cast<int32_t>(magic), 0, 0, 1, 19);
    }

    uint32_t expected_fp = 0;
    uint32_t computed_fp = 0;
    int32_t hmac_ok = 1;

    uint8_t mask[16];
    write_be32(mask, magic);
    memcpy(mask + 4, tx_id, 12);

    size_t pos = 20;
    size_t end = 20u + msg_len;
    while (pos + 4 <= end) {
        uint16_t atype = read_be16(pkt + pos);
        uint16_t alen = read_be16(pkt + pos + 2);
        size_t padded = (static_cast<size_t>(alen) + 3u) & ~3u;
        if (pos + 4 + padded > end) {
            return stun_gc_verify_packet(static_cast<int32_t>(magic), 0, 0, 1, 19);
        }
        const uint8_t *val = pkt + pos + 4;

        if (atype == ATTR_XOR_MAPPED_ADDRESS || atype == ATTR_XOR_RELAYED_ADDRESS || atype == ATTR_XOR_PEER_ADDRESS) {
            if (alen >= 8) {
                uint8_t family = val[1];
                uint16_t port = read_be16(val + 2) ^ static_cast<uint16_t>(magic >> 16);
                size_t abytes = (family == 1) ? 4 : 16;
                uint8_t unxored[16] = {};
                for (size_t i = 0; i < abytes && 4 + i < alen; ++i) {
                    unxored[i] = val[4 + i] ^ mask[i];
                }
                uint64_t ahash = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), unxored, abytes);
                stun_gc_push_xor_addr(atype, alen, family, port, ahash);
            }
        } else {
            stun_gc_push_attr(atype, alen);
        }

        if (atype == ATTR_MESSAGE_INTEGRITY && alen == 20) {
            uint8_t *tmp = static_cast<uint8_t *>(glorp_malloc(pos));
            memcpy(tmp, pkt, pos);
            write_be16(tmp + 2, static_cast<uint16_t>((pos - 20) + 24));
            uint8_t mac[20];
            hmac_sha1(hmac_key, key_len, tmp, pos, mac);
            glorp_free(tmp);
            uint8_t diff = 0;
            for (int i = 0; i < 20; ++i) diff |= (mac[i] ^ val[i]);
            hmac_ok = (diff == 0) ? 1 : 0;
        }

        if (atype == ATTR_FINGERPRINT && alen == 4) {
            expected_fp = read_be32(val);
            uint32_t c = static_cast<uint32_t>(crc32(0uL, pkt, static_cast<uInt>(pos)));
            computed_fp = c ^ STUN_FINGERPRINT_XOR;
        }

        pos += 4 + padded;
    }

    return stun_gc_verify_packet(
        static_cast<int32_t>(magic),
        static_cast<int32_t>(expected_fp),
        static_cast<int32_t>(computed_fp),
        hmac_ok,
        static_cast<int32_t>(end)
    );
}
