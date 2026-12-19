#ifndef EXTENSIONS_H
#define EXTENSIONS_H

#include "tls_types.h"

/* Parse an RFC 8446 extension vector into `TlsExtMap`, rejecting duplicate extension types. */
int tls_ext_map_parse(const uint8_t *ext_block, size_t ext_len,
                      size_t base_offset_in_msg,
                      TlsExtMap *map);

const TlsExtEntry *tls_ext_map_find(const TlsExtMap *map, uint16_t ext_type);

/* Decode all known extensions in `map` according to handshake context (`msg_type`, `is_hrr`). */
int tls_ext_decode_all(const TlsExtMap *map, uint8_t msg_type, bool is_hrr,
                       TlsParsedExtensions *out);

/* Server-side ALPN negotiation: picks first server-preferred protocol offered by client. */
int tls_negotiate_alpn(const TlsParsedExtensions *client_ext,
                       const char *const *server_protos, size_t server_count,
                       char out_proto[24], uint8_t *out_len);

/* Wire TLV writer helpers for building extension lists. */
typedef struct {
    uint8_t *buf;
    size_t cap;
    size_t pos;
} TlsBufWriter;

void tls_ext_write_sni(TlsBufWriter *w, const char *host);
void tls_ext_write_supported_versions_ch(TlsBufWriter *w);
void tls_ext_write_supported_versions_sh(TlsBufWriter *w, uint16_t ver);
void tls_ext_write_supported_groups(TlsBufWriter *w, const uint16_t *groups, size_t count);
void tls_ext_write_sig_algs(TlsBufWriter *w, const uint16_t *algs, size_t count);
void tls_ext_write_alpn_list(TlsBufWriter *w, const char *const *protos, size_t count);
void tls_ext_write_key_share_ch(TlsBufWriter *w, const TlsKeyShareEntry *shares, size_t count);
void tls_ext_write_key_share_sh(TlsBufWriter *w, const TlsKeyShareEntry *share);
void tls_ext_write_key_share_hrr(TlsBufWriter *w, uint16_t selected_group);
void tls_ext_write_cookie(TlsBufWriter *w, const uint8_t *cookie, size_t len);
void tls_ext_write_record_size_limit(TlsBufWriter *w, uint16_t limit);
void tls_ext_write_psk_modes(TlsBufWriter *w);
void tls_ext_write_psk_ch(TlsBufWriter *w, const uint8_t *identity, size_t id_len,
                          uint32_t obfuscated_age, size_t *out_binders_offset);
void tls_ext_write_psk_sh(TlsBufWriter *w, uint16_t selected_identity);

#endif /* EXTENSIONS_H */
