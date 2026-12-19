#ifndef RECORD_LAYER_H
#define RECORD_LAYER_H

#include "tls_types.h"

/* Frame a plaintext or AEAD-encrypted TLS 1.3 record into `out_wire`.
 * If `tx->active` is true, wraps `content` + `inner_type` + `pad_len` zero bytes into
 * `TLSCiphertext` (outer type 23, legacy_version 0x0303, IETF ChaCha20-Poly1305 AEAD).
 */
int tls_record_write(TlsTrafficState *tx,
                     uint8_t inner_type,
                     const uint8_t *content, size_t content_len,
                     size_t pad_len,
                     uint8_t *out_wire, size_t out_cap, size_t *out_written);

/* Parse and (if `rx->active`) AEAD-decrypt one TLS 1.3 record from `wire`.
 * Returns TLS_OK or negative RFC 8446 alert code.
 */
int tls_record_read(TlsTrafficState *rx,
                    const uint8_t *wire, size_t wire_len,
                    size_t *consumed,
                    uint8_t *out_inner_type,
                    uint8_t *out_plain, size_t plain_cap, size_t *out_plain_len);

/* Fragment a handshake or application buffer into multiple TLS records of at most `max_frag`. */
int tls_record_write_fragmented(TlsTrafficState *tx,
                                uint8_t inner_type,
                                const uint8_t *data, size_t data_len,
                                size_t max_frag, size_t pad_per_rec,
                                uint8_t *out_wire, size_t out_cap, size_t *out_written);

#endif /* RECORD_LAYER_H */
