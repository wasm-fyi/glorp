#include "record_layer.h"
#include "hkdf_sha256.h"
#include "monocypher.h"
#include <string.h>
#include <wasm_simd128.h>

/* SIMD128 trailing-zero scanner for RFC 8446 §5.4 TLSInnerPlaintext unpadding.
 * Returns index of the last non-zero byte (the true ContentType), or -1 if all zero.
 */
static int find_inner_content_type_simd(const uint8_t *buf, size_t len) {
    v128_t zero = wasm_i8x16_splat(0);
    size_t i = len;
    while (i >= 16u) {
        size_t base = i - 16u;
        v128_t v = wasm_v128_load(buf + base);
        uint16_t zmask = (uint16_t)wasm_i8x16_bitmask(wasm_i8x16_eq(v, zero));
        uint16_t nzmask = (uint16_t)(~zmask);
        if (nzmask != 0) {
            for (int lane = 15; lane >= 0; lane--) {
                if ((nzmask & (1u << lane)) != 0) {
                    return (int)(base + (size_t)lane);
                }
            }
        }
        i = base;
    }
    while (i > 0) {
        i--;
        if (buf[i] != 0) {
            return (int)i;
        }
    }
    return -1;
}

int tls_record_write(TlsTrafficState *tx,
                     uint8_t inner_type,
                     const uint8_t *content, size_t content_len,
                     size_t pad_len,
                     uint8_t *out_wire, size_t out_cap, size_t *out_written) {
    if (content_len > TLS_MAX_PLAINTEXT_LEN) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }

    if (!tx || !tx->active) {
        size_t total = TLS_RECORD_HDR_LEN + content_len;
        if (total > out_cap) return -(int)TLS_ALERT_RECORD_OVERFLOW;
        out_wire[0] = inner_type;
        tls_write_u16(out_wire + 1, TLS_LEGACY_VERSION);
        tls_write_u16(out_wire + 3, (uint16_t)content_len);
        if (content_len > 0) {
            memcpy(out_wire + TLS_RECORD_HDR_LEN, content, content_len);
        }
        *out_written = total;
        return TLS_OK;
    }

    /* RFC 8446 §5.2 TLSCiphertext */
    size_t inner_len = content_len + 1u + pad_len;
    size_t cipher_len = inner_len + TLS_AEAD_TAG_LEN;
    size_t total = TLS_RECORD_HDR_LEN + cipher_len;
    if (total > out_cap || inner_len > TLS_MAX_PLAINTEXT_LEN + 256u) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }

    uint8_t inner_buf[TLS_MAX_PLAINTEXT_LEN + 256u];
    if (content_len > 0) {
        memcpy(inner_buf, content, content_len);
    }
    inner_buf[content_len] = inner_type;
    if (pad_len > 0) {
        memset(inner_buf + content_len + 1u, 0, pad_len);
    }

    /* 5-byte TLSCiphertext header acts as AEAD Additional Data */
    out_wire[0] = TLS_CT_APPLICATION_DATA;
    tls_write_u16(out_wire + 1, TLS_LEGACY_VERSION);
    tls_write_u16(out_wire + 3, (uint16_t)cipher_len);

    uint8_t nonce[12];
    tls_build_record_nonce_simd(tx->iv, tx->seq, nonce);

    crypto_aead_ctx aead;
    crypto_aead_init_ietf(&aead, tx->key, nonce);
    crypto_aead_write(&aead,
                      out_wire + TLS_RECORD_HDR_LEN,
                      out_wire + TLS_RECORD_HDR_LEN + inner_len,
                      out_wire, TLS_RECORD_HDR_LEN,
                      inner_buf, inner_len);
    tx->seq++;
    *out_written = total;
    return TLS_OK;
}

int tls_record_read(TlsTrafficState *rx,
                    const uint8_t *wire, size_t wire_len,
                    size_t *consumed,
                    uint8_t *out_inner_type,
                    uint8_t *out_plain, size_t plain_cap, size_t *out_plain_len) {
    if (wire_len < TLS_RECORD_HDR_LEN) {
        return -(int)TLS_ALERT_DECODE_ERROR;
    }
    uint8_t outer_type = wire[0];
    uint16_t legacy_ver = tls_read_u16(wire + 1);
    uint16_t rec_len = tls_read_u16(wire + 3);

    if (legacy_ver != TLS_LEGACY_VERSION && legacy_ver != 0x0301u) {
        return -(int)TLS_ALERT_PROTOCOL_VERSION;
    }
    if ((size_t)rec_len + TLS_RECORD_HDR_LEN > wire_len) {
        return -(int)TLS_ALERT_DECODE_ERROR;
    }
    if (rec_len > TLS_MAX_PLAINTEXT_LEN + 256u + TLS_AEAD_TAG_LEN) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }

    *consumed = TLS_RECORD_HDR_LEN + (size_t)rec_len;

    /* Middlebox compatibility ChangeCipherSpec ignored per RFC 8446 §5 */
    if (outer_type == TLS_CT_CHANGE_CIPHER_SPEC) {
        if (rec_len != 1 || wire[TLS_RECORD_HDR_LEN] != 1u) {
            return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        }
        *out_inner_type = TLS_CT_CHANGE_CIPHER_SPEC;
        *out_plain_len = 0;
        return TLS_OK;
    }

    if (!rx || !rx->active) {
        if (rec_len > plain_cap) return -(int)TLS_ALERT_RECORD_OVERFLOW;
        memcpy(out_plain, wire + TLS_RECORD_HDR_LEN, rec_len);
        *out_inner_type = outer_type;
        *out_plain_len = rec_len;
        return TLS_OK;
    }

    if (outer_type != TLS_CT_APPLICATION_DATA) {
        /* Plaintext alert allowed during handshake, otherwise unexpected */
        if (outer_type == TLS_CT_ALERT && rec_len == 2) {
            if (plain_cap < 2) return -(int)TLS_ALERT_RECORD_OVERFLOW;
            out_plain[0] = wire[TLS_RECORD_HDR_LEN];
            out_plain[1] = wire[TLS_RECORD_HDR_LEN + 1];
            *out_inner_type = TLS_CT_ALERT;
            *out_plain_len = 2;
            return TLS_OK;
        }
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }

    if (rec_len < TLS_AEAD_TAG_LEN + 1u) {
        return -(int)TLS_ALERT_DECODE_ERROR;
    }
    size_t inner_len = (size_t)rec_len - TLS_AEAD_TAG_LEN;
    if (inner_len > TLS_MAX_PLAINTEXT_LEN + 256u) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }

    uint8_t inner_buf[TLS_MAX_PLAINTEXT_LEN + 256u];
    uint8_t nonce[12];
    tls_build_record_nonce_simd(rx->iv, rx->seq, nonce);

    crypto_aead_ctx aead;
    crypto_aead_init_ietf(&aead, rx->key, nonce);
    int bad = crypto_aead_read(&aead,
                               inner_buf,
                               wire + TLS_RECORD_HDR_LEN + inner_len,
                               wire, TLS_RECORD_HDR_LEN,
                               wire + TLS_RECORD_HDR_LEN, inner_len);
    if (bad != 0) {
        return -(int)TLS_ALERT_BAD_RECORD_MAC;
    }
    rx->seq++;

    int ct_idx = find_inner_content_type_simd(inner_buf, inner_len);
    if (ct_idx < 0) {
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }
    *out_inner_type = inner_buf[ct_idx];
    size_t payload_len = (size_t)ct_idx;
    if (payload_len > plain_cap) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }
    if (payload_len > 0) {
        memcpy(out_plain, inner_buf, payload_len);
    }
    *out_plain_len = payload_len;
    return TLS_OK;
}

int tls_record_write_fragmented(TlsTrafficState *tx,
                                uint8_t inner_type,
                                const uint8_t *data, size_t data_len,
                                size_t max_frag, size_t pad_per_rec,
                                uint8_t *out_wire, size_t out_cap, size_t *out_written) {
    if (max_frag == 0 || max_frag > TLS_MAX_PLAINTEXT_LEN) {
        max_frag = TLS_MAX_PLAINTEXT_LEN;
    }
    size_t total = 0;
    size_t off = 0;
    do {
        size_t chunk = data_len - off;
        if (chunk > max_frag) chunk = max_frag;
        size_t wrote = 0;
        int rc = tls_record_write(tx, inner_type, data + off, chunk, pad_per_rec,
                                  out_wire + total, out_cap - total, &wrote);
        if (rc != TLS_OK) return rc;
        total += wrote;
        off += chunk;
    } while (off < data_len);
    *out_written = total;
    return TLS_OK;
}
