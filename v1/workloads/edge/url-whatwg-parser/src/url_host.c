#include "url_host.h"
#include "url_tables.h"
#include "string.h"

static bool parse_ipv4_number(const char *s, size_t len, uint64_t *val_out, bool *validation_err) {
    if (len == 0) return false;
    int radix = 10;
    size_t off = 0;
    if (len >= 2 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
        radix = 16;
        off = 2;
        *validation_err = true;
    } else if (len >= 2 && s[0] == '0') {
        radix = 8;
        off = 1;
        *validation_err = true;
    }
    if (off == len) {
        *val_out = 0;
        return true;
    }
    uint64_t acc = 0;
    for (size_t i = off; i < len; i++) {
        uint8_t c = (uint8_t)s[i];
        int d = -1;
        if (radix == 10) {
            if (c >= '0' && c <= '9') d = c - '0';
        } else if (radix == 8) {
            if (c >= '0' && c <= '7') d = c - '0';
        } else {
            d = url_hex_val(c);
        }
        if (d < 0) return false;
        acc = acc * (uint64_t)radix + (uint64_t)d;
        if (acc > 0xFFFFFFFFULL) {
            /* Clamp check happens after loop, prevent u64 overflow */
            acc = 0x100000000ULL;
        }
    }
    *val_out = acc;
    return true;
}

static bool ends_in_ipv4_number(const char *s, size_t len) {
    if (len == 0) return false;
    size_t end = len;
    if (s[end - 1] == '.') {
        end--;
        if (end == 0) return false;
    }
    size_t start = end;
    while (start > 0 && s[start - 1] != '.') start--;
    size_t plen = end - start;
    if (plen == 0) return false;
    bool all_digits = true;
    for (size_t i = start; i < end; i++) {
        if (!url_is_digit((uint8_t)s[i])) {
            all_digits = false;
            break;
        }
    }
    if (all_digits) return true;
    bool dummy = false;
    uint64_t v = 0;
    return parse_ipv4_number(s + start, plen, &v, &dummy);
}

static bool parse_ipv4(const char *s, size_t len, uint32_t *out_addr) {
    uint64_t numbers[4];
    size_t count = 0;
    size_t start = 0;
    bool validation_err = false;

    for (size_t i = 0; i <= len; i++) {
        if (i == len || s[i] == '.') {
            size_t plen = i - start;
            if (plen == 0) {
                if (i == len && count > 0) {
                    validation_err = true;
                    break;
                }
                return false;
            }
            if (count >= 4) return false;
            uint64_t v = 0;
            if (!parse_ipv4_number(s + start, plen, &v, &validation_err)) return false;
            numbers[count++] = v;
            start = i + 1;
        }
    }
    (void)validation_err;
    if (count == 0) return false;
    for (size_t i = 0; i + 1 < count; i++) {
        if (numbers[i] > 255ULL) return false;
    }
    uint64_t limit = 1ULL << (8u * (5u - (uint32_t)count));
    if (numbers[count - 1] >= limit) return false;

    uint32_t ipv4 = (uint32_t)numbers[count - 1];
    for (size_t i = 0; i + 1 < count; i++) {
        ipv4 += (uint32_t)(numbers[i] << (8u * (3u - (uint32_t)i)));
    }
    *out_addr = ipv4;
    return true;
}

static bool parse_ipv6(const char *s, size_t len, uint16_t out[8]) {
    memset(out, 0, sizeof(uint16_t) * 8);
    int piece_idx = 0;
    int compress = -1;
    size_t p = 0;

    if (p < len && s[p] == ':') {
        if (p + 1 >= len || s[p + 1] != ':') return false;
        p += 2;
        piece_idx++;
        compress = piece_idx;
    }

    while (p < len) {
        if (piece_idx == 8) return false;
        if (s[p] == ':') {
            if (compress != -1) return false;
            p++;
            piece_idx++;
            compress = piece_idx;
            continue;
        }
        uint32_t value = 0;
        size_t digits = 0;
        while (digits < 4 && p < len && url_is_hex((uint8_t)s[p])) {
            value = (value << 4) | (uint32_t)url_hex_val((uint8_t)s[p]);
            p++;
            digits++;
        }
        if (p < len && s[p] == '.') {
            if (digits == 0) return false;
            p -= digits;
            if (piece_idx > 6) return false;
            int numbers_seen = 0;
            while (p < len) {
                uint32_t ipv4_piece = 0;
                bool has_val = false;
                if (numbers_seen > 0) {
                    if (s[p] == '.' && numbers_seen < 4) p++;
                    else return false;
                }
                if (p >= len || !url_is_digit((uint8_t)s[p])) return false;
                while (p < len && url_is_digit((uint8_t)s[p])) {
                    uint32_t num = (uint32_t)(s[p] - '0');
                    if (!has_val) {
                        ipv4_piece = num;
                        has_val = true;
                    } else if (ipv4_piece == 0) {
                        return false;
                    } else {
                        ipv4_piece = ipv4_piece * 10u + num;
                    }
                    if (ipv4_piece > 255u) return false;
                    p++;
                }
                out[piece_idx] = (uint16_t)((out[piece_idx] << 8) | ipv4_piece);
                numbers_seen++;
                if (numbers_seen == 2 || numbers_seen == 4) piece_idx++;
            }
            if (numbers_seen != 4) return false;
            break;
        } else if (p < len && s[p] == ':') {
            p++;
            if (p == len) return false;
        } else if (p < len) {
            return false;
        }
        out[piece_idx] = (uint16_t)value;
        piece_idx++;
    }

    if (compress != -1) {
        int swaps = piece_idx - compress;
        piece_idx = 7;
        while (piece_idx != 0 && swaps > 0) {
            uint16_t tmp = out[piece_idx];
            out[piece_idx] = out[compress + swaps - 1];
            out[compress + swaps - 1] = tmp;
            piece_idx--;
            swaps--;
        }
    } else if (piece_idx != 8) {
        return false;
    }
    return true;
}

static size_t percent_decode_into(const char *s, size_t len, char *out, size_t cap) {
    size_t w = 0;
    for (size_t i = 0; i < len && w < cap; i++) {
        if (s[i] == '%' && i + 2 < len && url_is_hex((uint8_t)s[i + 1]) && url_is_hex((uint8_t)s[i + 2])) {
            int hi = url_hex_val((uint8_t)s[i + 1]);
            int lo = url_hex_val((uint8_t)s[i + 2]);
            out[w++] = (char)((hi << 4) | lo);
            i += 2;
        } else {
            out[w++] = s[i];
        }
    }
    return w;
}

static bool parse_opaque_host(const char *s, size_t len, UrlHost *out) {
    size_t w = 0;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)s[i];
        if ((url_char_lut[c] & CLS_FORBIDDEN_H) != 0) return false;
        if ((url_char_lut[c] & ENC_C0_CONTROL) != 0) {
            if (w + 3 >= sizeof(out->text)) return false;
            out->text[w++] = '%';
            out->text[w++] = url_hex_upper[c >> 4];
            out->text[w++] = url_hex_upper[c & 0xFu];
        } else {
            if (w + 1 >= sizeof(out->text)) return false;
            out->text[w++] = (char)c;
        }
    }
    out->type = HOST_OPAQUE;
    out->text[w] = '\0';
    out->text_len = (uint16_t)w;
    return true;
}

bool url_parse_host(const char *input, size_t len, bool is_opaque, UrlHost *out) {
    memset(out, 0, sizeof(*out));
    if (len == 0) {
        out->type = HOST_EMPTY;
        return true;
    }
    if (input[0] == '[') {
        if (len < 2 || input[len - 1] != ']') return false;
        if (!parse_ipv6(input + 1, len - 2, out->ipv6)) return false;
        out->type = HOST_IPV6;
        return true;
    }
    if (is_opaque) {
        return parse_opaque_host(input, len, out);
    }

    char decoded[256];
    if (len >= sizeof(decoded)) return false;
    size_t dlen = percent_decode_into(input, len, decoded, sizeof(decoded) - 1);
    decoded[dlen] = '\0';

    /* ASCII lowercasing + forbidden domain code point check (ASCII subset) */
    for (size_t i = 0; i < dlen; i++) {
        uint8_t c = url_ascii_lower((uint8_t)decoded[i]);
        decoded[i] = (char)c;
        if ((url_char_lut[c] & CLS_FORBIDDEN_D) != 0) return false;
    }

    if (ends_in_ipv4_number(decoded, dlen)) {
        uint32_t addr = 0;
        if (!parse_ipv4(decoded, dlen, &addr)) return false;
        out->type = HOST_IPV4;
        out->ipv4 = addr;
        return true;
    }

    out->type = HOST_DOMAIN;
    memcpy(out->text, decoded, dlen);
    out->text[dlen] = '\0';
    out->text_len = (uint16_t)dlen;
    return true;
}

static size_t write_u32_dec(uint32_t v, char *out, size_t cap) {
    char tmp[12];
    size_t n = 0;
    do {
        tmp[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    } while (v > 0);
    size_t w = 0;
    while (n > 0 && w < cap) out[w++] = tmp[--n];
    return w;
}

static size_t write_u16_hex_lower(uint16_t v, char *out, size_t cap) {
    static const char hx[17] = "0123456789abcdef";
    char tmp[4];
    size_t n = 0;
    do {
        tmp[n++] = hx[v & 0xFu];
        v >>= 4;
    } while (v > 0);
    size_t w = 0;
    while (n > 0 && w < cap) out[w++] = tmp[--n];
    return w;
}

size_t url_serialize_host(const UrlHost *host, char *out, size_t cap) {
    size_t w = 0;
    if (host->type == HOST_IPV4) {
        for (int i = 0; i < 4; i++) {
            if (i > 0 && w < cap) out[w++] = '.';
            uint32_t octet = (host->ipv4 >> (24u - 8u * (uint32_t)i)) & 0xFFu;
            w += write_u32_dec(octet, out + w, cap - w);
        }
        return w;
    }
    if (host->type == HOST_IPV6) {
        int best_idx = -1, best_len = 1;
        int cur_idx = -1, cur_len = 0;
        for (int i = 0; i < 8; i++) {
            if (host->ipv6[i] == 0) {
                if (cur_idx == -1) { cur_idx = i; cur_len = 1; }
                else cur_len++;
                if (cur_len > best_len) {
                    best_idx = cur_idx;
                    best_len = cur_len;
                }
            } else {
                cur_idx = -1;
                cur_len = 0;
            }
        }
        if (w < cap) out[w++] = '[';
        bool ignore_zero = false;
        for (int i = 0; i < 8; i++) {
            if (ignore_zero && host->ipv6[i] == 0) continue;
            ignore_zero = false;
            if (best_idx == i) {
                if (w < cap) out[w++] = ':';
                if (w < cap) out[w++] = ':';
                ignore_zero = true;
                continue;
            }
            w += write_u16_hex_lower(host->ipv6[i], out + w, cap - w);
            if (i != 7 && w < cap) out[w++] = ':';
        }
        if (w < cap) out[w++] = ']';
        return w;
    }
    if (host->type == HOST_DOMAIN || host->type == HOST_OPAQUE) {
        size_t n = host->text_len < cap ? host->text_len : cap;
        memcpy(out, host->text, n);
        return n;
    }
    return 0;
}
