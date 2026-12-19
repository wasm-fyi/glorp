#ifndef KRB5_H
#define KRB5_H

#include <stdint.h>
#include <stddef.h>

/* ASN.1 DER Tags */
#define ASN1_INTEGER          0x02u
#define ASN1_BIT_STRING       0x03u
#define ASN1_OCTET_STRING     0x04u
#define ASN1_GENERALIZED_TIME 0x18u
#define ASN1_GENERAL_STRING   0x1Bu
#define ASN1_SEQUENCE         0x30u

#define ASN1_APP_TAG(n)       (0x60u | ((uint8_t)(n)))
#define ASN1_CTX_TAG(n)       (0xA0u | ((uint8_t)(n)))

/* RFC 4120 Message Types */
#define KRB_PVNO              5
#define KRB_AS_REQ            10
#define KRB_AS_REP            11
#define KRB_TGS_REQ           12
#define KRB_TGS_REP           13
#define KRB_AP_REQ            14

/* RFC 4120 Ticket Flags (32-bit MSB-first bitstring) */
#define KDC_OPT_FORWARDABLE   (1u << 30)
#define KDC_OPT_FORWARDED     (1u << 29)
#define KDC_OPT_PROXIABLE     (1u << 28)
#define KDC_OPT_PROXY         (1u << 27)
#define KDC_OPT_POSTDATED     (1u << 25)
#define KDC_OPT_INVALID       (1u << 24)
#define KDC_OPT_RENEWABLE     (1u << 23)
#define KDC_OPT_INITIAL       (1u << 22)
#define KDC_OPT_PRE_AUTHENT   (1u << 21)

#define KRB5_ALLOWED_CLOCK_SKEW 300LL
#define KRB5_ETYPE_AES128_CTS   17

typedef struct {
    uint8_t        tag;
    const uint8_t *val;
    size_t         len;
    size_t         total_len;
} DerTlv;

typedef struct {
    int32_t name_type;
    uint8_t count;
    char    comps[4][48];
} KrbPrincipalName;

typedef struct {
    int32_t etype;
    int32_t kvno;
    uint8_t cipher[512];
    size_t  cipher_len;
} KrbEncryptedData;

typedef struct {
    int32_t          tkt_vno;
    char             realm[48];
    KrbPrincipalName sname;
    KrbEncryptedData enc_part;
} KrbTicket;

typedef struct {
    uint32_t         flags;
    uint8_t          session_key[16];
    char             crealm[48];
    KrbPrincipalName cname;
    char             transited[128];
    int64_t          authtime;
    int64_t          starttime;
    int64_t          endtime;
    int64_t          renew_till;
} KrbEncTicketPart;

typedef struct {
    int32_t          auth_vno;
    char             crealm[48];
    KrbPrincipalName cname;
    uint32_t         cusec;
    int64_t          ctime;
    uint64_t         cksum_tag;
} KrbAuthenticator;

typedef struct {
    int32_t          pvno;
    int32_t          msg_type;
    uint32_t         kdc_options;
    KrbPrincipalName cname;
    char             realm[48];
    KrbPrincipalName sname;
    int64_t          till;
    uint32_t         nonce;
    uint8_t          has_padata_tgs_req;
    KrbTicket        padata_ticket;
} KrbKdcReq;

typedef struct {
    int32_t          pvno;
    int32_t          msg_type;
    uint32_t         ap_options;
    KrbTicket        ticket;
    KrbEncryptedData authenticator;
} KrbApReq;

typedef struct {
    int32_t kvno;
    uint8_t key[16];
} KrbKeytabEntry;

typedef struct {
    int64_t        now_epoch;
    KrbKeytabEntry keytab[4];
} KrbContext;

/* Wasm 3.0 WAT imports */
void krb_throw_fault(int32_t code);
uint64_t krb_gc_seal_ticket_ast(
    int32_t name_type, int32_t comp_count,
    uint64_t realm_hash, uint64_t name_hash,
    int32_t kvno, int32_t flags,
    int64_t authtime, int64_t endtime,
    uint32_t hops_ptr, int32_t hop_count
);
uint64_t krb5_guarded_exchange(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr);
uint64_t krb5_validate_exchange_c(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr);

/* DER parser / encoder */
int der_read_tlv(const uint8_t *buf, size_t len, size_t *off, DerTlv *out);
int der_expect_tag(const uint8_t *buf, size_t len, size_t *off, uint8_t tag, DerTlv *out);
int32_t der_decode_i32(const uint8_t *val, size_t len);
uint32_t der_decode_bitstring32(const uint8_t *val, size_t len);
int64_t der_decode_generalized_time(const uint8_t *val, size_t len);
uint64_t der_walk_tlv_tail(const uint8_t *buf, size_t len, size_t off, uint64_t acc, int depth);

size_t der_wrap_tlv(uint8_t tag, const uint8_t *body, size_t body_len, uint8_t *out);
size_t der_encode_i32(int32_t v, uint8_t *out);
size_t der_encode_bitstring32(uint32_t bits, uint8_t *out);
size_t der_encode_generalized_time(int64_t epoch, uint8_t *out);
size_t der_encode_general_string(const char *s, uint8_t *out);

/* Kerberos 5 codec & validator */
void krb5_encrypt_blob(const uint8_t key[16], uint32_t usage, const uint8_t *pt, size_t pt_len, uint8_t *ct, size_t *ct_len);
int krb5_decrypt_blob(const uint8_t key[16], uint32_t usage, const uint8_t *ct, size_t ct_len, uint8_t *pt, size_t *pt_len);

size_t krb5_encode_principal(const KrbPrincipalName *p, uint8_t *out);
int krb5_decode_principal(const uint8_t *buf, size_t len, KrbPrincipalName *out);

size_t krb5_encode_ticket(const KrbTicket *t, uint8_t *out);
int krb5_decode_ticket(const uint8_t *buf, size_t len, KrbTicket *out);

size_t krb5_encode_enc_ticket_part(const KrbEncTicketPart *ep, uint8_t *out);
int krb5_decode_enc_ticket_part(const uint8_t *buf, size_t len, KrbEncTicketPart *out);

size_t krb5_encode_authenticator(const KrbAuthenticator *au, uint8_t *out);
int krb5_decode_authenticator(const uint8_t *buf, size_t len, KrbAuthenticator *out);

size_t krb5_encode_ap_req(const KrbApReq *req, uint8_t *out);
int krb5_decode_ap_req(const uint8_t *buf, size_t len, KrbApReq *out);

size_t krb5_encode_kdc_req(const KrbKdcReq *req, uint8_t *out);
int krb5_decode_kdc_req(const uint8_t *buf, size_t len, KrbKdcReq *out);

int krb5_validate_transited_path(const char *crealm, const char *srealm, const char *transited, uint64_t *hop_hashes, int32_t *hop_count);
uint64_t krb5_run_scenario(const KrbContext *ctx, int32_t idx);

#endif
