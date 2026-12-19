#include "krb5.h"
#include "glorp_shim.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <string.h>

static void make_principal(KrbPrincipalName *p, int32_t ntype, const char *c0, const char *c1) {
    memset(p, 0, sizeof(*p));
    p->name_type = ntype;
    strncpy(p->comps[0], c0, 47);
    p->count = 1;
    if (c1 && c1[0]) {
        strncpy(p->comps[1], c1, 47);
        p->count = 2;
    }
}

uint64_t krb5_run_scenario(const KrbContext *ctx, int32_t idx) {
    static const char *const realms[4] = {
        "ATHENA.MIT.EDU",
        "ENG.MIT.EDU",
        "PROD.EXAMPLE.COM",
        "APP.CLOUD.LOCAL"
    };
    static const char *const users[4] = {
        "alice", "bob", "svc-deploy", "carol"
    };
    static const char *const services[4] = {
        "HTTP", "host", "ldap", "nfs"
    };

    const int kt_idx = idx & 3;
    const KrbKeytabEntry *kt = &ctx->keytab[kt_idx];
    const char *crealm = realms[idx & 3];
    const char *srealm = realms[(idx + 2) & 3];

    /* 1. Build & encode AS-REQ / TGS-REQ */
    KrbKdcReq kdc_req;
    memset(&kdc_req, 0, sizeof(kdc_req));
    kdc_req.pvno = KRB_PVNO;
    kdc_req.msg_type = (idx & 1) ? KRB_TGS_REQ : KRB_AS_REQ;
    kdc_req.kdc_options = KDC_OPT_FORWARDABLE | KDC_OPT_RENEWABLE | KDC_OPT_PRE_AUTHENT;
    make_principal(&kdc_req.cname, 1, users[idx & 3], "");
    strncpy(kdc_req.realm, crealm, 47);
    make_principal(&kdc_req.sname, 2, services[(idx >> 1) & 3], "app01.cloud.local");
    kdc_req.till = ctx->now_epoch + 28800;
    kdc_req.nonce = 0x10203040u ^ (uint32_t)idx;

    /* 2. Build encrypted EncTicketPart for Ticket */
    KrbEncTicketPart etp;
    memset(&etp, 0, sizeof(etp));
    etp.flags = KDC_OPT_FORWARDABLE | KDC_OPT_RENEWABLE | KDC_OPT_PRE_AUTHENT;
    if ((idx % 13) == 10) etp.flags |= KDC_OPT_INVALID; /* Negative: invalid ticket flag */
    for (int i = 0; i < 16; i++) {
        etp.session_key[i] = (uint8_t)((idx * 37 + i * 19) ^ 0xA5);
    }
    strncpy(etp.crealm, crealm, 47);
    etp.cname = kdc_req.cname;
    if ((idx % 13) == 11) {
        strncpy(etp.transited, "ENG.MIT.EDU,ROGUE.UNTRUSTED.NET", 127); /* Negative: untrusted hop */
    } else {
        strncpy(etp.transited, "ENG.MIT.EDU,CORE.TRUST.ORG", 127);
    }
    etp.authtime = ctx->now_epoch - 120;
    etp.starttime = ctx->now_epoch - 60;
    etp.endtime = ((idx % 13) == 9) ? (ctx->now_epoch - 10) : (ctx->now_epoch + 14400); /* Negative: expired */
    etp.renew_till = ctx->now_epoch + 86400;

    uint8_t etp_der[512];
    size_t etp_len = krb5_encode_enc_ticket_part(&etp, etp_der);

    KrbTicket ticket;
    memset(&ticket, 0, sizeof(ticket));
    ticket.tkt_vno = KRB_PVNO;
    strncpy(ticket.realm, srealm, 47);
    ticket.sname = kdc_req.sname;
    ticket.enc_part.etype = KRB5_ETYPE_AES128_CTS;
    ticket.enc_part.kvno = ((idx % 13) == 8) ? 99 : kt->kvno; /* Negative: bad KVNO */
    krb5_encrypt_blob(kt->key, 2, etp_der, etp_len, ticket.enc_part.cipher, &ticket.enc_part.cipher_len);

    if (kdc_req.msg_type == KRB_TGS_REQ) {
        kdc_req.has_padata_tgs_req = 1;
        kdc_req.padata_ticket = ticket;
    }

    uint8_t kdc_der[1400];
    size_t kdc_len = krb5_encode_kdc_req(&kdc_req, kdc_der);
    uint64_t kdc_walk_hash = der_walk_tlv_tail(kdc_der, kdc_len, 0, glorp_fnv1a64_init(), 0);

    KrbKdcReq decoded_kdc;
    if (krb5_decode_kdc_req(kdc_der, kdc_len, &decoded_kdc) != 0) {
        krb_throw_fault(-301);
    }
    if (decoded_kdc.pvno != KRB_PVNO ||
        (decoded_kdc.msg_type != KRB_AS_REQ && decoded_kdc.msg_type != KRB_TGS_REQ)) {
        krb_throw_fault(-302);
    }

    /* 3. Build & encode AP-REQ with encrypted Authenticator */
    KrbAuthenticator auth;
    memset(&auth, 0, sizeof(auth));
    auth.auth_vno = KRB_PVNO;
    strncpy(auth.crealm, crealm, 47);
    auth.cname = kdc_req.cname;
    auth.cksum_tag = kdc_walk_hash;
    auth.cusec = (uint32_t)(1000 + idx * 17);
    auth.ctime = ((idx % 13) == 12) ? (ctx->now_epoch - 900) : (ctx->now_epoch - 15); /* Negative: skew */

    uint8_t auth_der[320];
    size_t auth_len = krb5_encode_authenticator(&auth, auth_der);

    KrbApReq ap_req;
    memset(&ap_req, 0, sizeof(ap_req));
    ap_req.pvno = KRB_PVNO;
    ap_req.msg_type = KRB_AP_REQ;
    ap_req.ap_options = 0x40000000u;
    ap_req.ticket = ticket;
    ap_req.authenticator.etype = KRB5_ETYPE_AES128_CTS;
    ap_req.authenticator.kvno = 1;
    krb5_encrypt_blob(etp.session_key, 11, auth_der, auth_len, ap_req.authenticator.cipher, &ap_req.authenticator.cipher_len);

    uint8_t ap_der[1600];
    size_t ap_len = krb5_encode_ap_req(&ap_req, ap_der);
    if ((idx % 13) == 7) {
        ap_der[ap_len - 10] ^= 0xFFu; /* Negative: corrupt encrypted authenticator MAC */
    }

    /* --- Server-side AP-REQ ASN.1 DER decoding & RFC 4120 policy checks --- */
    uint64_t ap_walk_hash = der_walk_tlv_tail(ap_der, ap_len, 0, glorp_fnv1a64_init(), 0);
    KrbApReq srv_ap;
    if (krb5_decode_ap_req(ap_der, ap_len, &srv_ap) != 0) {
        krb_throw_fault(-301);
    }
    if (srv_ap.pvno != KRB_PVNO || srv_ap.msg_type != KRB_AP_REQ || srv_ap.ticket.tkt_vno != KRB_PVNO) {
        krb_throw_fault(-302);
    }

    /* Keytab KVNO lookup */
    const KrbKeytabEntry *matched_kt = NULL;
    for (int k = 0; k < 4; k++) {
        if (ctx->keytab[k].kvno == srv_ap.ticket.enc_part.kvno) {
            matched_kt = &ctx->keytab[k];
            break;
        }
    }
    if (!matched_kt) krb_throw_fault(-303);

    uint8_t dec_etp_buf[512];
    size_t dec_etp_len = 0;
    if (krb5_decrypt_blob(
            matched_kt->key, 2,
            srv_ap.ticket.enc_part.cipher, srv_ap.ticket.enc_part.cipher_len,
            dec_etp_buf, &dec_etp_len) != 0) {
        krb_throw_fault(-303);
    }

    KrbEncTicketPart srv_etp;
    if (krb5_decode_enc_ticket_part(dec_etp_buf, dec_etp_len, &srv_etp) != 0) {
        krb_throw_fault(-301);
    }

    /* Decrypt Authenticator with ticket session key */
    uint8_t dec_auth_buf[512];
    size_t dec_auth_len = 0;
    if (krb5_decrypt_blob(
            srv_etp.session_key, 11,
            srv_ap.authenticator.cipher, srv_ap.authenticator.cipher_len,
            dec_auth_buf, &dec_auth_len) != 0) {
        krb_throw_fault(-303);
    }
    KrbAuthenticator srv_auth;
    if (krb5_decode_authenticator(dec_auth_buf, dec_auth_len, &srv_auth) != 0) {
        krb_throw_fault(-301);
    }

    /* Ticket flag policy checks */
    if ((srv_etp.flags & KDC_OPT_INVALID) != 0 ||
        (srv_etp.flags & KDC_OPT_FORWARDABLE) == 0 ||
        (srv_etp.flags & KDC_OPT_RENEWABLE) == 0) {
        krb_throw_fault(-304);
    }

    /* Clock skew & ticket validity window checks */
    int64_t skew = ctx->now_epoch - srv_auth.ctime;
    if (skew < -KRB5_ALLOWED_CLOCK_SKEW || skew > KRB5_ALLOWED_CLOCK_SKEW) {
        krb_throw_fault(-305);
    }
    if (ctx->now_epoch < srv_etp.starttime || ctx->now_epoch > srv_etp.endtime ||
        srv_etp.endtime > srv_etp.renew_till) {
        krb_throw_fault(-305);
    }

    /* Transited realm path validation */
    uint64_t hop_hashes[16];
    int32_t hop_count = 0;
    if (krb5_validate_transited_path(
            srv_etp.crealm, srv_ap.ticket.realm, srv_etp.transited,
            hop_hashes, &hop_count) != 0) {
        krb_throw_fault(-306);
    }

    /* Materialize WasmGC PrincipalName + Ticket AST & tail-call realm hop hash */
    uint64_t realm_hash = XXH64(srv_etp.crealm, strlen(srv_etp.crealm), 1);
    uint64_t name_hash = XXH64(&srv_etp.cname, sizeof(KrbPrincipalName), srv_auth.cksum_tag);

    uint64_t gc_digest = krb_gc_seal_ticket_ast(
        srv_etp.cname.name_type,
        srv_etp.cname.count,
        realm_hash,
        name_hash,
        srv_ap.ticket.enc_part.kvno,
        (int32_t)srv_etp.flags,
        srv_etp.authtime,
        srv_etp.endtime,
        (uint32_t)(uintptr_t)hop_hashes,
        hop_count
    );

    return ap_walk_hash ^ gc_digest ^ srv_auth.cksum_tag;
}

uint64_t krb5_validate_exchange_c(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr) {
    const KrbContext *ctx = (const KrbContext *)(uintptr_t)ctx_ptr;
    int32_t *out_status = (int32_t *)(uintptr_t)status_ptr;
    uint64_t res = krb5_run_scenario(ctx, idx);
    *out_status = 1;
    return res;
}
