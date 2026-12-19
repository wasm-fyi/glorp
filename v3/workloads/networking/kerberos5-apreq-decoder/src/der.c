#include "krb5.h"
#include "glorp_shim.h"
#include <string.h>

int der_read_tlv(const uint8_t *buf, size_t len, size_t *off, DerTlv *out) {
    if (*off + 2 > len) return -1;
    size_t start = *off;
    uint8_t tag = buf[*off];
    uint8_t lb = buf[*off + 1];
    size_t pos = *off + 2;
    size_t vlen = 0;

    if ((lb & 0x80u) == 0) {
        vlen = lb;
    } else {
        uint8_t nbytes = lb & 0x7Fu;
        if (nbytes == 0 || nbytes > 3 || pos + nbytes > len) return -1;
        for (uint8_t i = 0; i < nbytes; i++) {
            vlen = (vlen << 8) | buf[pos++];
        }
        /* Strict DER: reject non-minimal long length */
        if (vlen < 128u || (nbytes > 1 && buf[*off + 2] == 0)) return -1;
    }
    if (pos + vlen > len) return -1;

    out->tag = tag;
    out->val = buf + pos;
    out->len = vlen;
    out->total_len = (pos + vlen) - start;
    *off = pos + vlen;
    return 0;
}

int der_expect_tag(const uint8_t *buf, size_t len, size_t *off, uint8_t tag, DerTlv *out) {
    if (der_read_tlv(buf, len, off, out) != 0) return -1;
    if (out->tag != tag) return -1;
    return 0;
}

int32_t der_decode_i32(const uint8_t *val, size_t len) {
    if (len == 0 || len > 4) return 0;
    /* Strict DER integer minimal encoding check */
    if (len > 1) {
        if ((val[0] == 0x00 && (val[1] & 0x80u) == 0) ||
            (val[0] == 0xFF && (val[1] & 0x80u) != 0)) {
            krb_throw_fault(-301);
        }
    }
    uint32_t acc = (val[0] & 0x80u) ? 0xFFFFFFFFu : 0u;
    for (size_t i = 0; i < len; i++) {
        acc = (acc << 8) | val[i];
    }
    return (int32_t)acc;
}

uint32_t der_decode_bitstring32(const uint8_t *val, size_t len) {
    if (len < 2 || len > 5 || val[0] > 7) return 0;
    uint32_t acc = 0;
    for (size_t i = 1; i < len; i++) {
        acc |= ((uint32_t)val[i]) << (24u - 8u * (uint32_t)(i - 1));
    }
    return acc;
}

static int parse_2d(const uint8_t *p) {
    if (p[0] < '0' || p[0] > '9' || p[1] < '0' || p[1] > '9') return -1;
    return (p[0] - '0') * 10 + (p[1] - '0');
}

/* Converts ASN.1 GeneralizedTime "YYYYMMDDHHMMSSZ" into UTC epoch seconds. */
int64_t der_decode_generalized_time(const uint8_t *val, size_t len) {
    if (len != 15 || val[14] != 'Z') return -1;
    int y_hi = parse_2d(val + 0);
    int y_lo = parse_2d(val + 2);
    int mo   = parse_2d(val + 4);
    int da   = parse_2d(val + 6);
    int hh   = parse_2d(val + 8);
    int mm   = parse_2d(val + 10);
    int ss   = parse_2d(val + 12);
    if (y_hi < 19 || y_lo < 0 || mo < 1 || mo > 12 || da < 1 || da > 31 ||
        hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) {
        return -1;
    }
    int year = y_hi * 100 + y_lo;
    static const int mdays[12] = { 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 };
    int64_t y = year - 1970;
    int64_t leaps = (year - 1969) / 4 - (year - 1901) / 100 + (year - 1601) / 400;
    int is_leap = ((year % 4 == 0 && year % 100 != 0) || (year % 400 == 0));
    int64_t days = y * 365 + leaps + mdays[mo - 1] + (da - 1);
    if (is_leap && mo > 2) days++;
    return days * 86400LL + (int64_t)hh * 3600LL + (int64_t)mm * 60LL + (int64_t)ss;
}

/* Tail-recursive ASN.1 DER structural checksum walker (uses Wasm 3.0 tail-call). */
uint64_t der_walk_tlv_tail(const uint8_t *buf, size_t len, size_t off, uint64_t acc, int depth) {
    if (off >= len) return acc;
    if (depth > 24) krb_throw_fault(-301);

    DerTlv tlv;
    size_t cur = off;
    if (der_read_tlv(buf, len, &cur, &tlv) != 0) {
        krb_throw_fault(-301);
    }

    acc = glorp_fnv1a64_u64(acc, ((uint64_t)tlv.tag << 32) | (uint64_t)tlv.len);
    if ((tlv.tag & 0x20u) != 0) {
        /* Constructed TLV: recurse into body, then tail-call next sibling */
        acc = der_walk_tlv_tail(tlv.val, tlv.len, 0, acc, depth + 1);
    } else {
        acc = glorp_fnv1a64_bytes(acc, tlv.val, tlv.len);
    }

    __attribute__((musttail))
    return der_walk_tlv_tail(buf, len, cur, acc, depth);
}

size_t der_wrap_tlv(uint8_t tag, const uint8_t *body, size_t body_len, uint8_t *out) {
    size_t pos = 0;
    out[pos++] = tag;
    if (body_len < 128u) {
        out[pos++] = (uint8_t)body_len;
    } else if (body_len < 256u) {
        out[pos++] = 0x81u;
        out[pos++] = (uint8_t)body_len;
    } else {
        out[pos++] = 0x82u;
        out[pos++] = (uint8_t)(body_len >> 8);
        out[pos++] = (uint8_t)(body_len & 0xFFu);
    }
    if (body && body_len > 0) {
        memmove(out + pos, body, body_len);
    }
    return pos + body_len;
}

size_t der_encode_i32(int32_t v, uint8_t *out) {
    uint8_t tmp[4];
    uint32_t uv = (uint32_t)v;
    size_t start = 0;
    tmp[0] = (uint8_t)(uv >> 24);
    tmp[1] = (uint8_t)(uv >> 16);
    tmp[2] = (uint8_t)(uv >> 8);
    tmp[3] = (uint8_t)uv;
    while (start < 3) {
        if (tmp[start] == 0x00 && (tmp[start + 1] & 0x80u) == 0) start++;
        else if (tmp[start] == 0xFF && (tmp[start + 1] & 0x80u) != 0) start++;
        else break;
    }
    return der_wrap_tlv(ASN1_INTEGER, tmp + start, 4 - start, out);
}

size_t der_encode_bitstring32(uint32_t bits, uint8_t *out) {
    uint8_t tmp[5];
    tmp[0] = 0;
    tmp[1] = (uint8_t)(bits >> 24);
    tmp[2] = (uint8_t)(bits >> 16);
    tmp[3] = (uint8_t)(bits >> 8);
    tmp[4] = (uint8_t)bits;
    return der_wrap_tlv(ASN1_BIT_STRING, tmp, 5, out);
}

size_t der_encode_generalized_time(int64_t epoch, uint8_t *out) {
    int64_t days = epoch / 86400LL;
    int64_t rem  = epoch % 86400LL;
    if (rem < 0) { rem += 86400LL; days--; }
    int hh = (int)(rem / 3600LL);
    int mm = (int)((rem % 3600LL) / 60LL);
    int ss = (int)(rem % 60LL);

    /* Howard Hinnant civil-from-days */
    int64_t z = days + 719468LL;
    int64_t era = (z >= 0 ? z : z - 146096LL) / 146097LL;
    uint32_t doe = (uint32_t)(z - era * 146097LL);
    uint32_t yoe = (doe - doe / 1460u + doe / 36524u - doe / 146096u) / 365u;
    int64_t y = (int64_t)yoe + era * 400LL;
    uint32_t doy = doe - (365u * yoe + yoe / 4u - yoe / 100u);
    uint32_t mp = (5u * doy + 2u) / 153u;
    uint32_t d = doy - (153u * mp + 2u) / 5u + 1u;
    uint32_t m = mp < 10u ? mp + 3u : mp - 9u;
    y += (m <= 2u);

    char ts[15];
    int yr = (int)y;
    ts[0]  = (char)('0' + (yr / 1000) % 10);
    ts[1]  = (char)('0' + (yr / 100) % 10);
    ts[2]  = (char)('0' + (yr / 10) % 10);
    ts[3]  = (char)('0' + yr % 10);
    ts[4]  = (char)('0' + (m / 10));
    ts[5]  = (char)('0' + (m % 10));
    ts[6]  = (char)('0' + (d / 10));
    ts[7]  = (char)('0' + (d % 10));
    ts[8]  = (char)('0' + (hh / 10));
    ts[9]  = (char)('0' + (hh % 10));
    ts[10] = (char)('0' + (mm / 10));
    ts[11] = (char)('0' + (mm % 10));
    ts[12] = (char)('0' + (ss / 10));
    ts[13] = (char)('0' + (ss % 10));
    ts[14] = 'Z';
    return der_wrap_tlv(ASN1_GENERALIZED_TIME, (const uint8_t *)ts, 15, out);
}

size_t der_encode_general_string(const char *s, uint8_t *out) {
    return der_wrap_tlv(ASN1_GENERAL_STRING, (const uint8_t *)s, strlen(s), out);
}
