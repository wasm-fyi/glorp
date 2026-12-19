#include "http_dfa.h"
#include "glorp_shim.h"
#include <string.h>

/* RFC 9110 tchar lookup table */
static bool is_tchar(uint8_t c) {
    if ((c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) return true;
    switch (c) {
        case '!': case '#': case '$': case '%': case '&': case '\'': case '*':
        case '+': case '-': case '.': case '^': case '_': case '`': case '|': case '~':
            return true;
        default:
            return false;
    }
}

static bool is_vchar_or_obs_text(uint8_t c) {
    return (c >= 0x21 && c <= 0x7e) || c >= 0x80;
}

static uint8_t to_lower_ascii(uint8_t c) {
    return (c >= 'A' && c <= 'Z') ? (uint8_t)(c + 32) : c;
}

static bool eq_ci(const uint8_t *a, size_t len, const char *lit) {
    size_t i = 0;
    while (lit[i] != '\0') {
        if (i >= len) return false;
        if (to_lower_ascii(a[i]) != (uint8_t)lit[i]) return false;
        i++;
    }
    return i == len;
}

static bool contains_ci_token(const uint8_t *a, size_t len, const char *tok) {
    size_t tlen = 0;
    while (tok[tlen]) tlen++;
    if (len < tlen) return false;
    for (size_t i = 0; i + tlen <= len; i++) {
        bool ok = true;
        for (size_t j = 0; j < tlen; j++) {
            if (to_lower_ascii(a[i + j]) != (uint8_t)tok[j]) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

static bool parse_u64_strict(const uint8_t *s, size_t len, uint64_t *out) {
    if (len == 0) return false;
    uint64_t acc = 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] < '0' || s[i] > '9') return false;
        uint64_t d = (uint64_t)(s[i] - '0');
        if (acc > (UINT64_MAX - d) / 10ULL) return false;
        acc = acc * 10ULL + d;
    }
    *out = acc;
    return true;
}

void ring_init(HttpRingBuf *rb) {
    rb->head = 0;
    rb->tail = 0;
    rb->count = 0;
}

size_t ring_push(HttpRingBuf *rb, const uint8_t *src, size_t len) {
    size_t free_space = HTTP_RING_CAP - rb->count;
    size_t n = len < free_space ? len : free_space;
    for (size_t i = 0; i < n; i++) {
        rb->buf[rb->tail] = src[i];
        rb->tail = (rb->tail + 1) & (HTTP_RING_CAP - 1);
    }
    rb->count += n;
    return n;
}

size_t ring_pop(HttpRingBuf *rb, uint8_t *dst, size_t max_len) {
    size_t n = rb->count < max_len ? rb->count : max_len;
    for (size_t i = 0; i < n; i++) {
        dst[i] = rb->buf[rb->head];
        rb->head = (rb->head + 1) & (HTTP_RING_CAP - 1);
    }
    rb->count -= n;
    return n;
}

static void fail_parser(HttpParser *p, HttpErrCode code) {
    p->state = DFA_ERROR;
    p->err = code;
}

static void finish_header_field(HttpParser *p) {
    if (p->num_headers >= HTTP_MAX_HEADERS) {
        fail_parser(p, HTTP_ERR_TOO_MANY_HEADERS);
        return;
    }
    uint16_t idx = p->num_headers++;
    p->headers[idx].name.off = p->cur_name_start;
    p->headers[idx].name.len = (uint16_t)(p->cur_val_start - p->cur_name_start);
    /* Recompute exact name len up to colon */
    uint16_t nlen = 0;
    while (p->cur_name_start + nlen < p->lin_len && p->linear[p->cur_name_start + nlen] != ':') {
        nlen++;
    }
    p->headers[idx].name.len = nlen;
    uint16_t vstart = p->cur_val_start;
    uint16_t vend = p->cur_val_end;
    if (vend < vstart) vend = vstart;
    p->headers[idx].value.off = vstart;
    p->headers[idx].value.len = (uint16_t)(vend - vstart);

    const uint8_t *nptr = p->linear + p->headers[idx].name.off;
    const uint8_t *vptr = p->linear + p->headers[idx].value.off;
    size_t vlen = p->headers[idx].value.len;

    if (eq_ci(nptr, nlen, "content-length")) {
        uint64_t cl = 0;
        if (!parse_u64_strict(vptr, vlen, &cl)) {
            fail_parser(p, HTTP_ERR_DUP_CL);
            return;
        }
        if (p->has_cl && p->content_length != cl) {
            fail_parser(p, HTTP_ERR_DUP_CL);
            return;
        }
        p->has_cl = true;
        p->content_length = cl;
    } else if (eq_ci(nptr, nlen, "transfer-encoding")) {
        if (contains_ci_token(vptr, vlen, "chunked")) {
            p->has_chunked = true;
        }
    }
    if (p->has_cl && p->has_chunked) {
        fail_parser(p, HTTP_ERR_SMUGGLE_CL_TE);
    }
}

void http_parser_init(HttpParser *p) {
    memset(p, 0, sizeof(*p));
    p->state = DFA_METHOD;
    p->body_hash = glorp_fnv1a64_init();
}

void http_parser_feed(HttpParser *p, HttpRingBuf *rb) {
    while (rb->count > 0 && p->state != DFA_DONE && p->state != DFA_ERROR) {
        uint8_t b = rb->buf[rb->head];
        rb->head = (rb->head + 1) & (HTTP_RING_CAP - 1);
        rb->count--;

        if (p->lin_len < HTTP_RING_CAP) {
            p->linear[p->lin_len] = b;
        }
        size_t pos = p->lin_len;
        p->lin_len++;

        switch (p->state) {
            case DFA_METHOD:
                if (b == ' ') {
                    if (pos == 0) { fail_parser(p, HTTP_ERR_INVALID_TOKEN); break; }
                    p->method.off = 0;
                    p->method.len = (uint16_t)pos;
                    p->target.off = (uint16_t)p->lin_len;
                    p->state = DFA_TARGET;
                } else if (!is_tchar(b)) {
                    fail_parser(p, HTTP_ERR_INVALID_TOKEN);
                }
                break;

            case DFA_TARGET:
                if (b == ' ') {
                    if (pos <= p->target.off) { fail_parser(p, HTTP_ERR_INVALID_TARGET); break; }
                    p->target.len = (uint16_t)(pos - p->target.off);
                    p->state = DFA_VER_H;
                } else if (b <= 0x20 || b >= 0x7f) {
                    fail_parser(p, HTTP_ERR_INVALID_TARGET);
                }
                break;

            case DFA_VER_H:
                if (b == 'H') p->state = DFA_VER_T1;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_T1:
                if (b == 'T') p->state = DFA_VER_T2;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_T2:
                if (b == 'T') p->state = DFA_VER_P;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_P:
                if (b == 'P') p->state = DFA_VER_SLASH;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_SLASH:
                if (b == '/') p->state = DFA_VER_MAJ;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_MAJ:
                if (b == '1') p->state = DFA_VER_DOT;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_DOT:
                if (b == '.') p->state = DFA_VER_MIN;
                else fail_parser(p, HTTP_ERR_BAD_VERSION);
                break;
            case DFA_VER_MIN:
                if (b == '0' || b == '1') {
                    p->minor_version = (uint8_t)(b - '0');
                    p->state = DFA_RL_CR;
                } else {
                    fail_parser(p, HTTP_ERR_BAD_VERSION);
                }
                break;

            case DFA_RL_CR:
                if (b == '\r') p->state = DFA_RL_LF;
                else fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_RL_LF:
                if (b == '\n') p->state = DFA_HDR_NAME_OR_END;
                else fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_HDR_NAME_OR_END:
                if (b == '\r') {
                    p->state = DFA_END_LF;
                } else if (b == ' ' || b == '\t') {
                    fail_parser(p, HTTP_ERR_OBS_FOLD);
                } else if (is_tchar(b)) {
                    p->cur_name_start = (uint16_t)pos;
                    p->state = DFA_HDR_NAME;
                } else {
                    fail_parser(p, HTTP_ERR_INVALID_TOKEN);
                }
                break;

            case DFA_HDR_NAME:
                if (b == ':') {
                    p->cur_val_start = (uint16_t)p->lin_len;
                    p->cur_val_end = p->cur_val_start;
                    p->state = DFA_HDR_OWS_PRE;
                } else if (!is_tchar(b)) {
                    fail_parser(p, HTTP_ERR_INVALID_TOKEN);
                }
                break;

            case DFA_HDR_OWS_PRE:
                if (b == ' ' || b == '\t') {
                    p->cur_val_start = (uint16_t)p->lin_len;
                    p->cur_val_end = p->cur_val_start;
                } else if (b == '\r') {
                    p->state = DFA_HDR_LF;
                } else if (is_vchar_or_obs_text(b)) {
                    p->cur_val_end = (uint16_t)p->lin_len;
                    p->state = DFA_HDR_VAL;
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_HDR_VAL:
                if (b == '\r') {
                    p->state = DFA_HDR_LF;
                } else if (b == ' ' || b == '\t') {
                    /* trailing OWS not folded into cur_val_end */
                } else if (is_vchar_or_obs_text(b)) {
                    p->cur_val_end = (uint16_t)p->lin_len;
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_HDR_LF:
                if (b == '\n') {
                    finish_header_field(p);
                    if (p->state != DFA_ERROR) {
                        p->state = DFA_HDR_NAME_OR_END;
                    }
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_END_LF:
                if (b == '\n') {
                    p->hdr_end_pos = p->lin_len;
                    if (p->has_chunked) {
                        p->chunk_hex_acc = 0;
                        p->chunk_hex_digits = 0;
                        p->state = DFA_CHUNK_SIZE;
                    } else if (p->has_cl && p->content_length > 0) {
                        p->body_remaining = p->content_length;
                        p->state = DFA_BODY_CL;
                    } else {
                        p->state = DFA_DONE;
                    }
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_BODY_CL:
                p->body_hash = glorp_fnv1a64_u64(p->body_hash, b);
                p->body_bytes_decoded++;
                p->body_remaining--;
                if (p->body_remaining == 0) {
                    p->state = DFA_DONE;
                }
                break;

            case DFA_CHUNK_SIZE: {
                int hv = -1;
                if (b >= '0' && b <= '9') hv = b - '0';
                else if (b >= 'a' && b <= 'f') hv = 10 + (b - 'a');
                else if (b >= 'A' && b <= 'F') hv = 10 + (b - 'A');

                if (hv >= 0) {
                    if (p->chunk_hex_digits >= 12) {
                        fail_parser(p, HTTP_ERR_BAD_CHUNK_HEX);
                        break;
                    }
                    p->chunk_hex_acc = (p->chunk_hex_acc << 4) | (uint64_t)hv;
                    p->chunk_hex_digits++;
                } else if (b == ';') {
                    if (p->chunk_hex_digits == 0) fail_parser(p, HTTP_ERR_BAD_CHUNK_HEX);
                    else p->state = DFA_CHUNK_EXT;
                } else if (b == '\r') {
                    if (p->chunk_hex_digits == 0) fail_parser(p, HTTP_ERR_BAD_CHUNK_HEX);
                    else p->state = DFA_CHUNK_LF;
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CHUNK_HEX);
                }
                break;
            }

            case DFA_CHUNK_EXT:
                if (b == '\r') p->state = DFA_CHUNK_LF;
                else if (b == '\n' || b == '\0') fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_CHUNK_LF:
                if (b == '\n') {
                    if (p->chunk_hex_acc == 0) {
                        p->state = DFA_TRAILER_START;
                    } else {
                        p->body_remaining = p->chunk_hex_acc;
                        p->state = DFA_CHUNK_DATA;
                    }
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_CHUNK_DATA:
                p->body_hash = glorp_fnv1a64_u64(p->body_hash, b);
                p->body_bytes_decoded++;
                p->body_remaining--;
                if (p->body_remaining == 0) {
                    p->state = DFA_CHUNK_DATA_CR;
                }
                break;

            case DFA_CHUNK_DATA_CR:
                if (b == '\r') p->state = DFA_CHUNK_DATA_LF;
                else fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_CHUNK_DATA_LF:
                if (b == '\n') {
                    p->chunk_hex_acc = 0;
                    p->chunk_hex_digits = 0;
                    p->state = DFA_CHUNK_SIZE;
                } else {
                    fail_parser(p, HTTP_ERR_BAD_CRLF);
                }
                break;

            case DFA_TRAILER_START:
                if (b == '\r') p->state = DFA_TRAILER_END_LF;
                else if (is_tchar(b)) p->state = DFA_TRAILER_LINE;
                else fail_parser(p, HTTP_ERR_INVALID_TOKEN);
                break;

            case DFA_TRAILER_LINE:
                if (b == '\r') p->state = DFA_TRAILER_LF;
                else if (b == '\n' || b == '\0') fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_TRAILER_LF:
                if (b == '\n') p->state = DFA_TRAILER_START;
                else fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_TRAILER_END_LF:
                if (b == '\n') p->state = DFA_DONE;
                else fail_parser(p, HTTP_ERR_BAD_CRLF);
                break;

            case DFA_DONE:
            case DFA_ERROR:
                break;
        }
    }
}
