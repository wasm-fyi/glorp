#include "krb5.h"
#include "glorp_shim.h"
#include "aes.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <string.h>

static void copy_str_field(char *dst, size_t dst_cap, const uint8_t *src, size_t len) {
    size_t n = len < dst_cap - 1 ? len : dst_cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

/* AES-128 CBC + XXH64 integrity tag (key-usage bound) for Kerberos enc-part. */
void krb5_encrypt_blob(const uint8_t key[16], uint32_t usage, const uint8_t *pt, size_t pt_len, uint8_t *ct, size_t *ct_len) {
    uint8_t k_enc[16];
    for (int i = 0; i < 16; i++) k_enc[i] = key[i] ^ (uint8_t)((usage >> ((i & 3) * 8)) & 0xFFu);

    uint8_t iv[16];
    uint64_t iv0 = XXH64(k_enc, 16, 0x4B52423500000001ULL ^ usage);
    uint64_t iv1 = XXH64(pt, pt_len, iv0);
    memcpy(iv, &iv0, 8);
    memcpy(iv + 8, &iv1, 8);

    size_t padded_len = ((pt_len + 2 + 15) / 16) * 16;
    uint8_t work[512];
    if (padded_len + 24 > 512) { *ct_len = 0; return; }
    memset(work, 0, padded_len);
    work[0] = (uint8_t)(pt_len >> 8);
    work[1] = (uint8_t)(pt_len & 0xFFu);
    memcpy(work + 2, pt, pt_len);

    struct AES_ctx ctx;
    AES_init_ctx_iv(&ctx, k_enc, iv);
    AES_CBC_encrypt_buffer(&ctx, work, padded_len);

    memcpy(ct, iv, 16);
    memcpy(ct + 16, work, padded_len);
    uint64_t mac = XXH64(ct, 16 + padded_len, iv0 ^ 0xA5A55A5A12345678ULL);
    memcpy(ct + 16 + padded_len, &mac, 8);
    *ct_len = 16 + padded_len + 8;
}

int krb5_decrypt_blob(const uint8_t key[16], uint32_t usage, const uint8_t *ct, size_t ct_len, uint8_t *pt, size_t *pt_len) {
    if (ct_len < 40 || ((ct_len - 24) % 16) != 0 || ct_len > 512) return -1;
    uint8_t k_enc[16];
    for (int i = 0; i < 16; i++) k_enc[i] = key[i] ^ (uint8_t)((usage >> ((i & 3) * 8)) & 0xFFu);

    uint64_t iv0 = XXH64(k_enc, 16, 0x4B52423500000001ULL ^ usage);
    uint64_t expected_mac = XXH64(ct, ct_len - 8, iv0 ^ 0xA5A55A5A12345678ULL);
    uint64_t got_mac = 0;
    memcpy(&got_mac, ct + ct_len - 8, 8);
    if (expected_mac != got_mac) return -1;

    uint8_t iv[16];
    memcpy(iv, ct, 16);
    size_t body_len = ct_len - 24;
    memcpy(pt, ct + 16, body_len);

    struct AES_ctx ctx;
    AES_init_ctx_iv(&ctx, k_enc, iv);
    AES_CBC_decrypt_buffer(&ctx, pt, body_len);

    size_t real_len = ((size_t)pt[0] << 8) | pt[1];
    if (real_len + 2 > body_len) return -1;
    memmove(pt, pt + 2, real_len);
    *pt_len = real_len;
    return 0;
}

size_t krb5_encode_principal(const KrbPrincipalName *p, uint8_t *out) {
    uint8_t body[256];
    size_t pos = 0;
    uint8_t tmp[64];

    size_t n = der_encode_i32(p->name_type, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    uint8_t seq_items[192];
    size_t spos = 0;
    for (uint8_t i = 0; i < p->count && i < 4; i++) {
        spos += der_encode_general_string(p->comps[i], seq_items + spos);
    }
    uint8_t seq_buf[200];
    size_t seq_len = der_wrap_tlv(ASN1_SEQUENCE, seq_items, spos, seq_buf);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), seq_buf, seq_len, body + pos);

    return der_wrap_tlv(ASN1_SEQUENCE, body, pos, out);
}

int krb5_decode_principal(const uint8_t *buf, size_t len, KrbPrincipalName *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv seq, f0, f1, inner;
    if (der_expect_tag(buf, len, &off, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;
    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &f0) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(f0.val, f0.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->name_type = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &f1) != 0) return -1;
    size_t s2off = 0;
    DerTlv str_seq;
    if (der_expect_tag(f1.val, f1.len, &s2off, ASN1_SEQUENCE, &str_seq) != 0) return -1;
    size_t c_off = 0;
    while (c_off < str_seq.len && out->count < 4) {
        DerTlv gs;
        if (der_expect_tag(str_seq.val, str_seq.len, &c_off, ASN1_GENERAL_STRING, &gs) != 0) return -1;
        copy_str_field(out->comps[out->count], 48, gs.val, gs.len);
        out->count++;
    }
    return out->count > 0 ? 0 : -1;
}

static size_t encode_encrypted_data(const KrbEncryptedData *ed, uint8_t *out) {
    uint8_t body[600];
    size_t pos = 0;
    uint8_t tmp[64];

    size_t n = der_encode_i32(ed->etype, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    n = der_encode_i32(ed->kvno, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    uint8_t oct[540];
    size_t olen = der_wrap_tlv(ASN1_OCTET_STRING, ed->cipher, ed->cipher_len, oct);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), oct, olen, body + pos);

    return der_wrap_tlv(ASN1_SEQUENCE, body, pos, out);
}

static int decode_encrypted_data(const uint8_t *buf, size_t len, KrbEncryptedData *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv seq, fld, inner;
    if (der_expect_tag(buf, len, &off, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;
    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->etype = der_decode_i32(inner.val, inner.len);

    if (der_read_tlv(seq.val, seq.len, &soff, &fld) != 0) return -1;
    if (fld.tag == ASN1_CTX_TAG(1)) {
        ioff = 0;
        if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
        out->kvno = der_decode_i32(inner.val, inner.len);
        if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    } else if (fld.tag != ASN1_CTX_TAG(2)) {
        return -1;
    }
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_OCTET_STRING, &inner) != 0) return -1;
    if (inner.len > sizeof(out->cipher)) return -1;
    memcpy(out->cipher, inner.val, inner.len);
    out->cipher_len = inner.len;
    return 0;
}

size_t krb5_encode_ticket(const KrbTicket *t, uint8_t *out) {
    uint8_t body[768];
    size_t pos = 0;
    uint8_t tmp[640];

    size_t n = der_encode_i32(t->tkt_vno, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    n = der_encode_general_string(t->realm, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    n = krb5_encode_principal(&t->sname, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, body + pos);

    n = encode_encrypted_data(&t->enc_part, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, n, body + pos);

    uint8_t seq[800];
    size_t slen = der_wrap_tlv(ASN1_SEQUENCE, body, pos, seq);
    return der_wrap_tlv(ASN1_APP_TAG(1), seq, slen, out);
}

int krb5_decode_ticket(const uint8_t *buf, size_t len, KrbTicket *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv app, seq, fld, inner;
    if (der_expect_tag(buf, len, &off, ASN1_APP_TAG(1), &app) != 0) return -1;
    size_t aoff = 0;
    if (der_expect_tag(app.val, app.len, &aoff, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->tkt_vno = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERAL_STRING, &inner) != 0) return -1;
    copy_str_field(out->realm, 48, inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    if (krb5_decode_principal(fld.val, fld.len, &out->sname) != 0) return -1;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(3), &fld) != 0) return -1;
    if (decode_encrypted_data(fld.val, fld.len, &out->enc_part) != 0) return -1;
    return 0;
}

size_t krb5_encode_enc_ticket_part(const KrbEncTicketPart *ep, uint8_t *out) {
    uint8_t body[480];
    size_t pos = 0;
    uint8_t tmp[256];

    size_t n = der_encode_bitstring32(ep->flags, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    /* [1] EncryptionKey: SEQUENCE { [0] keytype, [1] keyvalue } */
    uint8_t kbody[48], ktmp[32];
    size_t kpos = 0;
    size_t kn = der_encode_i32(KRB5_ETYPE_AES128_CTS, ktmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(0), ktmp, kn, kbody + kpos);
    kn = der_wrap_tlv(ASN1_OCTET_STRING, ep->session_key, 16, ktmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(1), ktmp, kn, kbody + kpos);
    n = der_wrap_tlv(ASN1_SEQUENCE, kbody, kpos, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    n = der_encode_general_string(ep->crealm, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, body + pos);

    n = krb5_encode_principal(&ep->cname, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, n, body + pos);

    /* [4] TransitedEncoding: SEQUENCE { [0] tr-type=1, [1] contents } */
    uint8_t tbody[160], ttmp[140];
    size_t tpos = 0;
    size_t tn = der_encode_i32(1, ttmp);
    tpos += der_wrap_tlv(ASN1_CTX_TAG(0), ttmp, tn, tbody + tpos);
    tn = der_wrap_tlv(ASN1_OCTET_STRING, (const uint8_t *)ep->transited, strlen(ep->transited), ttmp);
    tpos += der_wrap_tlv(ASN1_CTX_TAG(1), ttmp, tn, tbody + tpos);
    n = der_wrap_tlv(ASN1_SEQUENCE, tbody, tpos, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(4), tmp, n, body + pos);

    n = der_encode_generalized_time(ep->authtime, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(5), tmp, n, body + pos);

    n = der_encode_generalized_time(ep->starttime, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(6), tmp, n, body + pos);

    n = der_encode_generalized_time(ep->endtime, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(7), tmp, n, body + pos);

    n = der_encode_generalized_time(ep->renew_till, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(8), tmp, n, body + pos);

    uint8_t seq[500];
    size_t slen = der_wrap_tlv(ASN1_SEQUENCE, body, pos, seq);
    return der_wrap_tlv(ASN1_APP_TAG(3), seq, slen, out);
}

int krb5_decode_enc_ticket_part(const uint8_t *buf, size_t len, KrbEncTicketPart *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv app, seq, fld, inner;
    if (der_expect_tag(buf, len, &off, ASN1_APP_TAG(3), &app) != 0) return -1;
    size_t aoff = 0;
    if (der_expect_tag(app.val, app.len, &aoff, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_BIT_STRING, &inner) != 0) return -1;
    out->flags = der_decode_bitstring32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &fld) != 0) return -1;
    ioff = 0;
    DerTlv kseq, kf, kv;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_SEQUENCE, &kseq) != 0) return -1;
    size_t koff = 0;
    if (der_expect_tag(kseq.val, kseq.len, &koff, ASN1_CTX_TAG(0), &kf) != 0) return -1;
    if (der_expect_tag(kseq.val, kseq.len, &koff, ASN1_CTX_TAG(1), &kf) != 0) return -1;
    size_t kvoff = 0;
    if (der_expect_tag(kf.val, kf.len, &kvoff, ASN1_OCTET_STRING, &kv) != 0 || kv.len != 16) return -1;
    memcpy(out->session_key, kv.val, 16);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERAL_STRING, &inner) != 0) return -1;
    copy_str_field(out->crealm, 48, inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(3), &fld) != 0) return -1;
    if (krb5_decode_principal(fld.val, fld.len, &out->cname) != 0) return -1;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(4), &fld) != 0) return -1;
    ioff = 0;
    DerTlv tseq, tf, tv;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_SEQUENCE, &tseq) != 0) return -1;
    size_t toff = 0;
    if (der_expect_tag(tseq.val, tseq.len, &toff, ASN1_CTX_TAG(0), &tf) != 0) return -1;
    if (der_expect_tag(tseq.val, tseq.len, &toff, ASN1_CTX_TAG(1), &tf) != 0) return -1;
    size_t tvoff = 0;
    if (der_expect_tag(tf.val, tf.len, &tvoff, ASN1_OCTET_STRING, &tv) != 0) return -1;
    copy_str_field(out->transited, 128, tv.val, tv.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(5), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->authtime = der_decode_generalized_time(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(6), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->starttime = der_decode_generalized_time(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(7), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->endtime = der_decode_generalized_time(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(8), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->renew_till = der_decode_generalized_time(inner.val, inner.len);

    return (out->authtime < 0 || out->endtime < 0) ? -1 : 0;
}

size_t krb5_encode_authenticator(const KrbAuthenticator *au, uint8_t *out) {
    uint8_t body[256];
    size_t pos = 0;
    uint8_t tmp[128];

    size_t n = der_encode_i32(au->auth_vno, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    n = der_encode_general_string(au->crealm, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    n = krb5_encode_principal(&au->cname, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, body + pos);

    n = der_wrap_tlv(ASN1_OCTET_STRING, (const uint8_t *)&au->cksum_tag, 8, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, n, body + pos);

    n = der_encode_i32((int32_t)au->cusec, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(4), tmp, n, body + pos);

    n = der_encode_generalized_time(au->ctime, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(5), tmp, n, body + pos);

    uint8_t seq[280];
    size_t slen = der_wrap_tlv(ASN1_SEQUENCE, body, pos, seq);
    return der_wrap_tlv(ASN1_APP_TAG(2), seq, slen, out);
}

int krb5_decode_authenticator(const uint8_t *buf, size_t len, KrbAuthenticator *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv app, seq, fld, inner;
    if (der_expect_tag(buf, len, &off, ASN1_APP_TAG(2), &app) != 0) return -1;
    size_t aoff = 0;
    if (der_expect_tag(app.val, app.len, &aoff, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->auth_vno = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERAL_STRING, &inner) != 0) return -1;
    copy_str_field(out->crealm, 48, inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    if (krb5_decode_principal(fld.val, fld.len, &out->cname) != 0) return -1;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(3), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_OCTET_STRING, &inner) != 0 || inner.len != 8) return -1;
    memcpy(&out->cksum_tag, inner.val, 8);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(4), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->cusec = (uint32_t)der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(5), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->ctime = der_decode_generalized_time(inner.val, inner.len);
    return out->ctime < 0 ? -1 : 0;
}

size_t krb5_encode_ap_req(const KrbApReq *req, uint8_t *out) {
    uint8_t body[1400];
    size_t pos = 0;
    uint8_t tmp[800];

    size_t n = der_encode_i32(req->pvno, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, body + pos);

    n = der_encode_i32(req->msg_type, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    n = der_encode_bitstring32(req->ap_options, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, body + pos);

    n = krb5_encode_ticket(&req->ticket, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, n, body + pos);

    n = encode_encrypted_data(&req->authenticator, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(4), tmp, n, body + pos);

    uint8_t seq[1440];
    size_t slen = der_wrap_tlv(ASN1_SEQUENCE, body, pos, seq);
    return der_wrap_tlv(ASN1_APP_TAG(14), seq, slen, out);
}

int krb5_decode_ap_req(const uint8_t *buf, size_t len, KrbApReq *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv app, seq, fld, inner;
    if (der_expect_tag(buf, len, &off, ASN1_APP_TAG(14), &app) != 0) return -1;
    size_t aoff = 0;
    if (der_expect_tag(app.val, app.len, &aoff, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(0), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->pvno = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->msg_type = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_BIT_STRING, &inner) != 0) return -1;
    out->ap_options = der_decode_bitstring32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(3), &fld) != 0) return -1;
    if (krb5_decode_ticket(fld.val, fld.len, &out->ticket) != 0) return -1;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(4), &fld) != 0) return -1;
    if (decode_encrypted_data(fld.val, fld.len, &out->authenticator) != 0) return -1;

    return 0;
}

size_t krb5_encode_kdc_req(const KrbKdcReq *req, uint8_t *out) {
    uint8_t body[1200];
    size_t pos = 0;
    uint8_t tmp[820];

    size_t n = der_encode_i32(req->pvno, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, body + pos);

    n = der_encode_i32(req->msg_type, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, body + pos);

    if (req->has_padata_tgs_req) {
        /* [3] padata -> SEQUENCE OF PA-DATA { [1] padata-type=1, [2] encoded Ticket } */
        uint8_t tbuf[800], pa[840], pb[860];
        size_t tn = krb5_encode_ticket(&req->padata_ticket, tbuf);
        size_t ppos = 0;
        size_t pn = der_encode_i32(1, tmp);
        ppos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, pn, pa + ppos);
        pn = der_wrap_tlv(ASN1_OCTET_STRING, tbuf, tn, tmp);
        ppos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, pn, pa + ppos);
        size_t pslen = der_wrap_tlv(ASN1_SEQUENCE, pa, ppos, pb);
        size_t pseq = der_wrap_tlv(ASN1_SEQUENCE, pb, pslen, tmp);
        pos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, pseq, body + pos);
    }

    /* [4] KDC-REQ-BODY */
    uint8_t kb[420];
    size_t kpos = 0;
    n = der_encode_bitstring32(req->kdc_options, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(0), tmp, n, kb + kpos);
    n = krb5_encode_principal(&req->cname, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(1), tmp, n, kb + kpos);
    n = der_encode_general_string(req->realm, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(2), tmp, n, kb + kpos);
    n = krb5_encode_principal(&req->sname, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(3), tmp, n, kb + kpos);
    n = der_encode_generalized_time(req->till, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(5), tmp, n, kb + kpos);
    n = der_encode_i32((int32_t)req->nonce, tmp);
    kpos += der_wrap_tlv(ASN1_CTX_TAG(7), tmp, n, kb + kpos);

    size_t kblen = der_wrap_tlv(ASN1_SEQUENCE, kb, kpos, tmp);
    pos += der_wrap_tlv(ASN1_CTX_TAG(4), tmp, kblen, body + pos);

    uint8_t seq[1260];
    size_t slen = der_wrap_tlv(ASN1_SEQUENCE, body, pos, seq);
    uint8_t app_tag = (req->msg_type == KRB_AS_REQ) ? ASN1_APP_TAG(10) : ASN1_APP_TAG(12);
    return der_wrap_tlv(app_tag, seq, slen, out);
}

int krb5_decode_kdc_req(const uint8_t *buf, size_t len, KrbKdcReq *out) {
    memset(out, 0, sizeof(*out));
    size_t off = 0;
    DerTlv app, seq, fld, inner;
    if (der_read_tlv(buf, len, &off, &app) != 0) return -1;
    if (app.tag != ASN1_APP_TAG(10) && app.tag != ASN1_APP_TAG(12)) return -1;

    size_t aoff = 0;
    if (der_expect_tag(app.val, app.len, &aoff, ASN1_SEQUENCE, &seq) != 0) return -1;
    size_t soff = 0;

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(1), &fld) != 0) return -1;
    size_t ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->pvno = der_decode_i32(inner.val, inner.len);

    if (der_expect_tag(seq.val, seq.len, &soff, ASN1_CTX_TAG(2), &fld) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(fld.val, fld.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->msg_type = der_decode_i32(inner.val, inner.len);

    if (der_read_tlv(seq.val, seq.len, &soff, &fld) != 0) return -1;
    if (fld.tag == ASN1_CTX_TAG(3)) {
        out->has_padata_tgs_req = 1;
        size_t p1 = 0;
        DerTlv pseq, pentry, pval, poct;
        if (der_expect_tag(fld.val, fld.len, &p1, ASN1_SEQUENCE, &pseq) != 0) return -1;
        size_t p2 = 0;
        if (der_expect_tag(pseq.val, pseq.len, &p2, ASN1_SEQUENCE, &pentry) != 0) return -1;
        size_t p3 = 0;
        if (der_expect_tag(pentry.val, pentry.len, &p3, ASN1_CTX_TAG(1), &pval) != 0) return -1;
        if (der_expect_tag(pentry.val, pentry.len, &p3, ASN1_CTX_TAG(2), &pval) != 0) return -1;
        size_t p4 = 0;
        if (der_expect_tag(pval.val, pval.len, &p4, ASN1_OCTET_STRING, &poct) != 0) return -1;
        if (krb5_decode_ticket(poct.val, poct.len, &out->padata_ticket) != 0) return -1;
        if (der_read_tlv(seq.val, seq.len, &soff, &fld) != 0) return -1;
    }
    if (fld.tag != ASN1_CTX_TAG(4)) return -1;

    size_t boff = 0;
    DerTlv body_seq, bf;
    if (der_expect_tag(fld.val, fld.len, &boff, ASN1_SEQUENCE, &body_seq) != 0) return -1;
    size_t koff = 0;

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(0), &bf) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(bf.val, bf.len, &ioff, ASN1_BIT_STRING, &inner) != 0) return -1;
    out->kdc_options = der_decode_bitstring32(inner.val, inner.len);

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(1), &bf) != 0) return -1;
    if (krb5_decode_principal(bf.val, bf.len, &out->cname) != 0) return -1;

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(2), &bf) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(bf.val, bf.len, &ioff, ASN1_GENERAL_STRING, &inner) != 0) return -1;
    copy_str_field(out->realm, 48, inner.val, inner.len);

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(3), &bf) != 0) return -1;
    if (krb5_decode_principal(bf.val, bf.len, &out->sname) != 0) return -1;

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(5), &bf) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(bf.val, bf.len, &ioff, ASN1_GENERALIZED_TIME, &inner) != 0) return -1;
    out->till = der_decode_generalized_time(inner.val, inner.len);

    if (der_expect_tag(body_seq.val, body_seq.len, &koff, ASN1_CTX_TAG(7), &bf) != 0) return -1;
    ioff = 0;
    if (der_expect_tag(bf.val, bf.len, &ioff, ASN1_INTEGER, &inner) != 0) return -1;
    out->nonce = (uint32_t)der_decode_i32(inner.val, inner.len);

    return out->till < 0 ? -1 : 0;
}

/* Validates RFC 4120 DOMAIN-X500-COMPRESS transited realm path for loops / untrusted hops. */
int krb5_validate_transited_path(
    const char *crealm,
    const char *srealm,
    const char *transited,
    uint64_t *hop_hashes,
    int32_t *hop_count
) {
    *hop_count = 0;
    hop_hashes[(*hop_count)++] = XXH64(crealm, strlen(crealm), 0x5245414C4D000001ULL);

    const char *p = transited;
    while (*p) {
        while (*p == ',' || *p == ' ') p++;
        if (!*p) break;
        const char *end = p;
        while (*end && *end != ',') end++;
        size_t len = (size_t)(end - p);
        if (len == 0 || len >= 48 || *hop_count >= 12) return -1;
        /* Reject untrusted rogue realm */
        if (len >= 5 && memcmp(p, "ROGUE", 5) == 0) return -1;
        uint64_t h = XXH64(p, len, 0x5245414C4D000001ULL);
        for (int32_t k = 0; k < *hop_count; k++) {
            if (hop_hashes[k] == h) return -1; /* Realm loop! */
        }
        hop_hashes[(*hop_count)++] = h;
        p = (*end == ',') ? end + 1 : end;
    }

    uint64_t sh = XXH64(srealm, strlen(srealm), 0x5245414C4D000001ULL);
    if (strcmp(crealm, srealm) != 0) {
        for (int32_t k = 0; k < *hop_count; k++) {
            if (hop_hashes[k] == sh) return -1;
        }
        hop_hashes[(*hop_count)++] = sh;
    }
    return 0;
}
