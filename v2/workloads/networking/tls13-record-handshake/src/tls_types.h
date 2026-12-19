#ifndef TLS_TYPES_H
#define TLS_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* RFC 8446 ContentType */
#define TLS_CT_CHANGE_CIPHER_SPEC 20u
#define TLS_CT_ALERT              21u
#define TLS_CT_HANDSHAKE          22u
#define TLS_CT_APPLICATION_DATA   23u

/* RFC 8446 ProtocolVersion */
#define TLS_LEGACY_VERSION        0x0303u
#define TLS_VERSION_1_3           0x0304u

/* RFC 8446 HandshakeType */
#define TLS_HS_CLIENT_HELLO         1u
#define TLS_HS_SERVER_HELLO         2u
#define TLS_HS_NEW_SESSION_TICKET   4u
#define TLS_HS_ENCRYPTED_EXTENSIONS 8u
#define TLS_HS_CERTIFICATE         11u
#define TLS_HS_CERTIFICATE_VERIFY  15u
#define TLS_HS_FINISHED            20u
#define TLS_HS_KEY_UPDATE          24u
#define TLS_HS_MESSAGE_HASH       254u

/* RFC 8446 Cipher Suites */
#define TLS_AES_128_GCM_SHA256       0x1301u
#define TLS_AES_256_GCM_SHA384       0x1302u
#define TLS_CHACHA20_POLY1305_SHA256 0x1303u

/* RFC 8446 Named Groups */
#define TLS_GROUP_SECP256R1 0x0017u
#define TLS_GROUP_SECP384R1 0x0018u
#define TLS_GROUP_X25519    0x001du
#define TLS_GROUP_X448      0x001eu

/* RFC 8446 Signature Schemes */
#define TLS_SIG_ECDSA_SECP256R1_SHA256 0x0403u
#define TLS_SIG_RSA_PSS_RSAE_SHA256    0x0804u
#define TLS_SIG_ED25519                0x0807u

/* RFC 8446 ExtensionType */
#define TLS_EXT_SERVER_NAME            0x0000u
#define TLS_EXT_SUPPORTED_GROUPS       0x000au
#define TLS_EXT_SIGNATURE_ALGORITHMS   0x000du
#define TLS_EXT_ALPN                   0x0010u
#define TLS_EXT_RECORD_SIZE_LIMIT      0x001cu
#define TLS_EXT_PRE_SHARED_KEY         0x0029u
#define TLS_EXT_EARLY_DATA             0x002au
#define TLS_EXT_SUPPORTED_VERSIONS     0x002bu
#define TLS_EXT_COOKIE                 0x002cu
#define TLS_EXT_PSK_KEY_EXCHANGE_MODES 0x002du
#define TLS_EXT_KEY_SHARE              0x0033u

/* RFC 8446 Alert Descriptions */
#define TLS_ALERT_CLOSE_NOTIFY             0u
#define TLS_ALERT_UNEXPECTED_MESSAGE      10u
#define TLS_ALERT_BAD_RECORD_MAC          20u
#define TLS_ALERT_RECORD_OVERFLOW         22u
#define TLS_ALERT_HANDSHAKE_FAILURE       40u
#define TLS_ALERT_ILLEGAL_PARAMETER       47u
#define TLS_ALERT_DECODE_ERROR            50u
#define TLS_ALERT_DECRYPT_ERROR           51u
#define TLS_ALERT_PROTOCOL_VERSION        70u
#define TLS_ALERT_MISSING_EXTENSION      109u
#define TLS_ALERT_UNSUPPORTED_EXTENSION  110u
#define TLS_ALERT_NO_APPLICATION_PROTOCOL 120u

/* Return codes (0 = OK, negative = -alert_description) */
#define TLS_OK 0

/* Record layer limits */
#define TLS_RECORD_HDR_LEN        5u
#define TLS_AEAD_TAG_LEN         16u
#define TLS_MAX_PLAINTEXT_LEN  4096u
#define TLS_MAX_RECORD_WIRE    (TLS_RECORD_HDR_LEN + TLS_MAX_PLAINTEXT_LEN + 256u + TLS_AEAD_TAG_LEN)

/* Extension TLV map capacity */
#define TLS_MAX_EXT_ENTRIES 16u
#define TLS_MAX_ALPN_PROTOS  6u
#define TLS_MAX_KEY_SHARES   4u
#define TLS_MAX_GROUPS       8u
#define TLS_MAX_SIG_ALGS     8u

/* Handshake transcript buffer capacity */
#define TLS_TRANSCRIPT_CAP 16384u

typedef struct {
    uint16_t type;
    uint16_t len;
    const uint8_t *data;
    size_t wire_offset;
} TlsExtEntry;

typedef struct {
    TlsExtEntry entries[TLS_MAX_EXT_ENTRIES];
    uint32_t count;
} TlsExtMap;

typedef struct {
    uint8_t buf[TLS_TRANSCRIPT_CAP];
    size_t len;
} TlsTranscript;

typedef struct {
    uint8_t secret[32];
    uint8_t key[32];
    uint8_t iv[12];
    uint64_t seq;
    bool active;
} TlsTrafficState;

typedef struct {
    uint8_t early_secret[32];
    uint8_t handshake_secret[32];
    uint8_t master_secret[32];
    uint8_t binder_key[32];
    uint8_t c_hs_secret[32];
    uint8_t s_hs_secret[32];
    uint8_t c_app_secret[32];
    uint8_t s_app_secret[32];
    uint8_t resumption_secret[32];
} TlsKeySchedule;

typedef struct {
    uint16_t group;
    uint16_t key_len;
    uint8_t key[64];
} TlsKeyShareEntry;

typedef struct {
    char sni[64];
    uint16_t sni_len;
    uint16_t groups[TLS_MAX_GROUPS];
    uint8_t group_count;
    uint16_t sig_algs[TLS_MAX_SIG_ALGS];
    uint8_t sig_alg_count;
    char alpn[TLS_MAX_ALPN_PROTOS][24];
    uint8_t alpn_lens[TLS_MAX_ALPN_PROTOS];
    uint8_t alpn_count;
    TlsKeyShareEntry key_shares[TLS_MAX_KEY_SHARES];
    uint8_t key_share_count;
    bool has_tls13;
    uint16_t selected_version;
    uint16_t hrr_selected_group;
    uint16_t record_size_limit;
    uint8_t cookie[48];
    uint16_t cookie_len;
    bool has_psk_dhe_ke;
    bool has_psk;
    uint8_t psk_identity[64];
    uint16_t psk_identity_len;
    uint32_t psk_obfuscated_age;
    uint8_t psk_binder[32];
    size_t psk_binders_offset_in_msg;
    uint16_t psk_selected_identity;
} TlsParsedExtensions;

/* Big-endian wire helpers */
static inline uint16_t tls_read_u16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}
static inline uint32_t tls_read_u24(const uint8_t *p) {
    return ((uint32_t)p[0] << 16) | ((uint32_t)p[1] << 8) | (uint32_t)p[2];
}
static inline uint32_t tls_read_u32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}
static inline void tls_write_u16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xffu);
}
static inline void tls_write_u24(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 16) & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)(v & 0xffu);
}
static inline void tls_write_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)((v >> 24) & 0xffu);
    p[1] = (uint8_t)((v >> 16) & 0xffu);
    p[2] = (uint8_t)((v >> 8) & 0xffu);
    p[3] = (uint8_t)(v & 0xffu);
}

#endif /* TLS_TYPES_H */
