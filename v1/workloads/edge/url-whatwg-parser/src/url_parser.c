#include "url_parser.h"
#include "url_tables.h"
#include "glorp_shim.h"
#include "string.h"

typedef enum {
    ST_SCHEME_START,
    ST_SCHEME,
    ST_NO_SCHEME,
    ST_SPECIAL_REL_OR_AUTH,
    ST_PATH_OR_AUTH,
    ST_SPECIAL_AUTH_IGNORE_SLASHES,
    ST_AUTHORITY,
    ST_HOST,
    ST_PORT,
    ST_FILE,
    ST_FILE_SLASH,
    ST_FILE_HOST,
    ST_PATH_START,
    ST_PATH,
    ST_OPAQUE_PATH,
    ST_QUERY,
    ST_FRAGMENT
} UrlState;

static size_t append_pct_encoded(const char *src, size_t len, uint16_t mask, char *dst, size_t dst_len, size_t cap) {
    size_t w = dst_len;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)src[i];
        if ((url_char_lut[c] & mask) != 0) {
            if (w + 3 <= cap) {
                dst[w++] = '%';
                dst[w++] = url_hex_upper[c >> 4];
                dst[w++] = url_hex_upper[c & 0xFu];
            }
        } else {
            if (w + 1 <= cap) dst[w++] = (char)c;
        }
    }
    return w;
}

static size_t append_pct_char(uint8_t c, uint16_t mask, char *dst, size_t dst_len, size_t cap) {
    char ch = (char)c;
    return append_pct_encoded(&ch, 1, mask, dst, dst_len, cap);
}

static void push_segment(UrlRecord *u, const char *seg, size_t len) {
    if (u->seg_count >= URL_MAX_SEGMENTS) return;
    if (u->path_pool_len + len > sizeof(u->path_pool)) {
        len = sizeof(u->path_pool) - u->path_pool_len;
    }
    u->seg_off[u->seg_count] = u->path_pool_len;
    u->seg_len[u->seg_count] = (uint16_t)len;
    memcpy(u->path_pool + u->path_pool_len, seg, len);
    u->path_pool_len += (uint16_t)len;
    u->seg_count++;
}

static void shorten_path(UrlRecord *u) {
    if (u->seg_count == 0) return;
    if (u->scheme_len == 4 && memcmp(u->scheme, "file", 4) == 0 && u->seg_count == 1) {
        const char *s = u->path_pool + u->seg_off[0];
        if (url_is_normalized_windows_drive_letter(s, u->seg_len[0])) return;
    }
    u->seg_count--;
}

static void copy_path_from(UrlRecord *dst, const UrlRecord *src) {
    dst->has_opaque_path = src->has_opaque_path;
    dst->opaque_path_len = src->opaque_path_len;
    memcpy(dst->opaque_path, src->opaque_path, src->opaque_path_len);
    dst->seg_count = src->seg_count;
    dst->path_pool_len = src->path_pool_len;
    memcpy(dst->path_pool, src->path_pool, src->path_pool_len);
    for (uint16_t i = 0; i < src->seg_count; i++) {
        dst->seg_off[i] = src->seg_off[i];
        dst->seg_len[i] = src->seg_len[i];
    }
}

static bool is_special(const UrlRecord *u) {
    return url_is_special_scheme(u->scheme, u->scheme_len);
}

static bool is_file_scheme(const UrlRecord *u) {
    return u->scheme_len == 4 && memcmp(u->scheme, "file", 4) == 0;
}

static bool starts_with_windows_drive(const char *s, size_t rem) {
    if (rem < 2) return false;
    if (!url_is_windows_drive_letter(s, 2)) return false;
    if (rem == 2) return true;
    char c2 = s[2];
    return c2 == '/' || c2 == '\\' || c2 == '?' || c2 == '#';
}

bool url_parse(const char *input, size_t len, const UrlRecord *base, UrlRecord *out) {
    memset(out, 0, sizeof(*out));
    out->port = -1;

    /* Step 1-2: trim leading/trailing C0 controls and spaces */
    size_t start = 0, end = len;
    while (start < end && url_is_c0_or_space((uint8_t)input[start])) start++;
    while (end > start && url_is_c0_or_space((uint8_t)input[end - 1])) end--;

    /* Step 3: remove ASCII tab and newline */
    char *clean = (char *)glorp_malloc(end - start + 1);
    if (!clean) return false;
    size_t clen = 0;
    for (size_t i = start; i < end; i++) {
        if (!url_is_tab_or_newline((uint8_t)input[i])) {
            clean[clen++] = input[i];
        }
    }
    clean[clen] = '\0';

    char buf[512];
    size_t buf_len = 0;
    bool at_sign_seen = false;
    bool inside_brackets = false;
    bool password_token_seen = false;

    UrlState state = ST_SCHEME_START;
    size_t i = 0;

    while (i <= clen) {
        int ch = (i < clen) ? (uint8_t)clean[i] : -1; /* -1 = EOF */
        switch (state) {
        case ST_SCHEME_START:
            if (ch >= 0 && url_is_alpha((uint8_t)ch)) {
                buf_len = 0;
                buf[buf_len++] = (char)url_ascii_lower((uint8_t)ch);
                state = ST_SCHEME;
            } else {
                state = ST_NO_SCHEME;
                continue; /* reconsume */
            }
            break;

        case ST_SCHEME:
            if (ch >= 0 && url_is_scheme_cont((uint8_t)ch)) {
                if (buf_len + 1 < sizeof(buf)) {
                    buf[buf_len++] = (char)url_ascii_lower((uint8_t)ch);
                }
            } else if (ch == ':') {
                if (buf_len >= sizeof(out->scheme)) return false;
                memcpy(out->scheme, buf, buf_len);
                out->scheme[buf_len] = '\0';
                out->scheme_len = (uint16_t)buf_len;
                buf_len = 0;

                if (is_file_scheme(out)) {
                    state = ST_FILE;
                } else if (is_special(out) && base && base->scheme_len == out->scheme_len &&
                           memcmp(base->scheme, out->scheme, out->scheme_len) == 0) {
                    state = ST_SPECIAL_REL_OR_AUTH;
                } else if (is_special(out)) {
                    state = ST_SPECIAL_AUTH_IGNORE_SLASHES;
                } else if (i + 1 < clen && clean[i + 1] == '/') {
                    state = ST_PATH_OR_AUTH;
                    i++;
                } else {
                    out->has_opaque_path = true;
                    out->opaque_path_len = 0;
                    state = ST_OPAQUE_PATH;
                }
            } else {
                buf_len = 0;
                state = ST_NO_SCHEME;
                i = 0;
                continue;
            }
            break;

        case ST_NO_SCHEME:
            if (!base || (base->has_opaque_path && ch != '#')) {
                return false;
            } else if (base->has_opaque_path && ch == '#') {
                memcpy(out->scheme, base->scheme, base->scheme_len);
                out->scheme_len = base->scheme_len;
                copy_path_from(out, base);
                out->has_query = base->has_query;
                out->query_len = base->query_len;
                memcpy(out->query, base->query, base->query_len);
                out->has_fragment = true;
                out->fragment_len = 0;
                state = ST_FRAGMENT;
            } else if (!is_file_scheme(base)) {
                state = ST_PATH_OR_AUTH; /* relative state */
                /* Handle relative state inline */
                memcpy(out->scheme, base->scheme, base->scheme_len);
                out->scheme_len = base->scheme_len;
                if (ch == '/') {
                    state = ST_SPECIAL_REL_OR_AUTH;
                    /* Special vs non-special relative slash */
                    if (is_special(out) && i + 1 < clen && (clean[i + 1] == '/' || clean[i + 1] == '\\')) {
                        state = ST_SPECIAL_AUTH_IGNORE_SLASHES;
                    } else if (!is_special(out) && i + 1 < clen && clean[i + 1] == '/') {
                        state = ST_PATH_OR_AUTH;
                    } else {
                        out->username_len = base->username_len;
                        memcpy(out->username, base->username, base->username_len);
                        out->password_len = base->password_len;
                        memcpy(out->password, base->password, base->password_len);
                        out->host = base->host;
                        out->port = base->port;
                        state = ST_PATH;
                        continue;
                    }
                } else if (is_special(out) && ch == '\\') {
                    state = ST_SPECIAL_REL_OR_AUTH;
                } else {
                    out->username_len = base->username_len;
                    memcpy(out->username, base->username, base->username_len);
                    out->password_len = base->password_len;
                    memcpy(out->password, base->password, base->password_len);
                    out->host = base->host;
                    out->port = base->port;
                    copy_path_from(out, base);
                    out->has_query = base->has_query;
                    out->query_len = base->query_len;
                    memcpy(out->query, base->query, base->query_len);
                    if (ch == '?') {
                        out->has_query = true;
                        out->query_len = 0;
                        state = ST_QUERY;
                    } else if (ch == '#') {
                        out->has_fragment = true;
                        out->fragment_len = 0;
                        state = ST_FRAGMENT;
                    } else if (ch >= 0) {
                        out->has_query = false;
                        out->query_len = 0;
                        shorten_path(out);
                        state = ST_PATH;
                        continue;
                    }
                }
            } else {
                state = ST_FILE;
                continue;
            }
            break;

        case ST_SPECIAL_REL_OR_AUTH:
            if (ch == '/' && i + 1 < clen && clean[i + 1] == '/') {
                state = ST_SPECIAL_AUTH_IGNORE_SLASHES;
                i++;
            } else {
                state = ST_PATH_OR_AUTH;
                /* Relative fallback for special scheme */
                if (base && base->scheme_len == out->scheme_len &&
                    memcmp(base->scheme, out->scheme, out->scheme_len) == 0 && ch != '/' && ch != '\\') {
                    out->username_len = base->username_len;
                    memcpy(out->username, base->username, base->username_len);
                    out->password_len = base->password_len;
                    memcpy(out->password, base->password, base->password_len);
                    out->host = base->host;
                    out->port = base->port;
                    copy_path_from(out, base);
                    out->has_query = base->has_query;
                    out->query_len = base->query_len;
                    memcpy(out->query, base->query, base->query_len);
                    if (ch == '?') {
                        out->has_query = true;
                        out->query_len = 0;
                        state = ST_QUERY;
                    } else if (ch == '#') {
                        out->has_fragment = true;
                        out->fragment_len = 0;
                        state = ST_FRAGMENT;
                    } else if (ch >= 0) {
                        out->has_query = false;
                        out->query_len = 0;
                        shorten_path(out);
                        state = ST_PATH;
                        continue;
                    }
                } else {
                    state = ST_SPECIAL_AUTH_IGNORE_SLASHES;
                    continue;
                }
            }
            break;

        case ST_PATH_OR_AUTH:
            if (ch == '/') {
                state = ST_AUTHORITY;
            } else {
                state = ST_PATH;
                continue;
            }
            break;

        case ST_SPECIAL_AUTH_IGNORE_SLASHES:
            if (ch != '/' && ch != '\\') {
                state = ST_AUTHORITY;
                continue;
            }
            break;

        case ST_AUTHORITY:
            if (ch == '@') {
                if (at_sign_seen) {
                    if (password_token_seen) {
                        out->password_len = (uint16_t)append_pct_encoded("%40", 3, 0, out->password, out->password_len, sizeof(out->password) - 1);
                    } else {
                        out->username_len = (uint16_t)append_pct_encoded("%40", 3, 0, out->username, out->username_len, sizeof(out->username) - 1);
                    }
                }
                at_sign_seen = true;
                for (size_t k = 0; k < buf_len; k++) {
                    uint8_t c = (uint8_t)buf[k];
                    if (c == ':' && !password_token_seen) {
                        password_token_seen = true;
                        continue;
                    }
                    if (password_token_seen) {
                        out->password_len = (uint16_t)append_pct_char(c, ENC_USERINFO, out->password, out->password_len, sizeof(out->password) - 1);
                    } else {
                        out->username_len = (uint16_t)append_pct_char(c, ENC_USERINFO, out->username, out->username_len, sizeof(out->username) - 1);
                    }
                }
                buf_len = 0;
            } else if (ch < 0 || ch == '/' || ch == '?' || ch == '#' || (is_special(out) && ch == '\\')) {
                if (at_sign_seen && buf_len == 0) return false;
                i -= buf_len + 1;
                buf_len = 0;
                state = ST_HOST;
            } else {
                if (buf_len + 1 < sizeof(buf)) buf[buf_len++] = (char)ch;
            }
            break;

        case ST_HOST:
            if (ch == ':' && !inside_brackets) {
                if (buf_len == 0 && is_special(out)) return false;
                if (is_file_scheme(out)) {
                    /* File host transition */
                }
                if (!url_parse_host(buf, buf_len, !is_special(out), &out->host)) return false;
                buf_len = 0;
                state = ST_PORT;
            } else if (ch < 0 || ch == '/' || ch == '?' || ch == '#' || (is_special(out) && ch == '\\')) {
                i--;
                if (is_special(out) && buf_len == 0) return false;
                if (!url_parse_host(buf, buf_len, !is_special(out), &out->host)) return false;
                buf_len = 0;
                state = ST_PATH_START;
            } else {
                if (ch == '[') inside_brackets = true;
                else if (ch == ']') inside_brackets = false;
                if (buf_len + 1 < sizeof(buf)) buf[buf_len++] = (char)ch;
            }
            break;

        case ST_PORT:
            if (ch >= 0 && url_is_digit((uint8_t)ch)) {
                if (buf_len + 1 < sizeof(buf)) buf[buf_len++] = (char)ch;
            } else if (ch < 0 || ch == '/' || ch == '?' || ch == '#' || (is_special(out) && ch == '\\')) {
                if (buf_len > 0) {
                    uint32_t port = 0;
                    for (size_t k = 0; k < buf_len; k++) {
                        port = port * 10u + (uint32_t)(buf[k] - '0');
                        if (port > 65535u) return false;
                    }
                    int32_t def = url_special_scheme_port(out->scheme, out->scheme_len);
                    out->port = ((int32_t)port == def) ? -1 : (int32_t)port;
                    buf_len = 0;
                }
                state = ST_PATH_START;
                continue;
            } else {
                return false;
            }
            break;

        case ST_FILE:
            memcpy(out->scheme, "file", 4);
            out->scheme_len = 4;
            out->host.type = HOST_EMPTY;
            if (ch == '/' || ch == '\\') {
                state = ST_FILE_SLASH;
            } else if (base && is_file_scheme(base)) {
                out->host = base->host;
                copy_path_from(out, base);
                out->has_query = base->has_query;
                out->query_len = base->query_len;
                memcpy(out->query, base->query, base->query_len);
                if (ch == '?') {
                    out->has_query = true;
                    out->query_len = 0;
                    state = ST_QUERY;
                } else if (ch == '#') {
                    out->has_fragment = true;
                    out->fragment_len = 0;
                    state = ST_FRAGMENT;
                } else if (ch >= 0) {
                    out->has_query = false;
                    out->query_len = 0;
                    if (!starts_with_windows_drive(clean + i, clen - i)) {
                        shorten_path(out);
                    } else {
                        out->seg_count = 0;
                        out->path_pool_len = 0;
                    }
                    state = ST_PATH;
                    continue;
                }
            } else {
                state = ST_PATH;
                continue;
            }
            break;

        case ST_FILE_SLASH:
            if (ch == '/' || ch == '\\') {
                state = ST_FILE_HOST;
            } else {
                if (base && is_file_scheme(base)) {
                    out->host = base->host;
                    if (!starts_with_windows_drive(clean + i, clen - i) &&
                        base->seg_count > 0 &&
                        url_is_normalized_windows_drive_letter(base->path_pool + base->seg_off[0], base->seg_len[0])) {
                        push_segment(out, base->path_pool + base->seg_off[0], base->seg_len[0]);
                    }
                }
                state = ST_PATH;
                continue;
            }
            break;

        case ST_FILE_HOST:
            if (ch < 0 || ch == '/' || ch == '\\' || ch == '?' || ch == '#') {
                i--;
                if (buf_len == 2 && url_is_windows_drive_letter(buf, 2)) {
                    i -= 2;
                    buf_len = 0;
                    state = ST_PATH;
                } else if (buf_len == 0) {
                    out->host.type = HOST_EMPTY;
                    state = ST_PATH_START;
                } else {
                    if (!url_parse_host(buf, buf_len, false, &out->host)) return false;
                    if (out->host.type == HOST_DOMAIN && out->host.text_len == 9 &&
                        memcmp(out->host.text, "localhost", 9) == 0) {
                        out->host.type = HOST_EMPTY;
                        out->host.text_len = 0;
                    }
                    buf_len = 0;
                    state = ST_PATH_START;
                }
            } else {
                if (buf_len + 1 < sizeof(buf)) buf[buf_len++] = (char)ch;
            }
            break;

        case ST_PATH_START:
            if (is_special(out)) {
                state = ST_PATH;
                if (ch != '/' && ch != '\\') continue;
            } else if (ch == '?') {
                out->has_query = true;
                out->query_len = 0;
                state = ST_QUERY;
            } else if (ch == '#') {
                out->has_fragment = true;
                out->fragment_len = 0;
                state = ST_FRAGMENT;
            } else if (ch >= 0) {
                state = ST_PATH;
                if (ch != '/') continue;
            }
            break;

        case ST_PATH:
            if (ch < 0 || ch == '/' || (is_special(out) && ch == '\\') || ch == '?' || ch == '#') {
                if (url_is_double_dot_segment(buf, buf_len)) {
                    shorten_path(out);
                    if (ch != '/' && !(is_special(out) && ch == '\\')) {
                        push_segment(out, "", 0);
                    }
                } else if (url_is_single_dot_segment(buf, buf_len) &&
                           ch != '/' && !(is_special(out) && ch == '\\')) {
                    push_segment(out, "", 0);
                } else if (!url_is_single_dot_segment(buf, buf_len)) {
                    if (is_file_scheme(out) && out->seg_count == 0 && url_is_windows_drive_letter(buf, buf_len)) {
                        buf[1] = ':';
                    }
                    push_segment(out, buf, buf_len);
                }
                buf_len = 0;
                if (ch == '?') {
                    out->has_query = true;
                    out->query_len = 0;
                    state = ST_QUERY;
                } else if (ch == '#') {
                    out->has_fragment = true;
                    out->fragment_len = 0;
                    state = ST_FRAGMENT;
                }
            } else {
                buf_len = append_pct_char((uint8_t)ch, ENC_PATH, buf, buf_len, sizeof(buf) - 1);
            }
            break;

        case ST_OPAQUE_PATH:
            if (ch == '?') {
                out->has_query = true;
                out->query_len = 0;
                state = ST_QUERY;
            } else if (ch == '#') {
                out->has_fragment = true;
                out->fragment_len = 0;
                state = ST_FRAGMENT;
            } else if (ch >= 0) {
                out->opaque_path_len = (uint16_t)append_pct_char(
                    (uint8_t)ch, ENC_C0_CONTROL, out->opaque_path, out->opaque_path_len, sizeof(out->opaque_path) - 1);
            }
            break;

        case ST_QUERY:
            if (ch < 0 || ch == '#') {
                uint16_t qmask = is_special(out) ? ENC_SPECIAL_Q : ENC_QUERY;
                out->query_len = (uint16_t)append_pct_encoded(buf, buf_len, qmask, out->query, 0, sizeof(out->query) - 1);
                buf_len = 0;
                if (ch == '#') {
                    out->has_fragment = true;
                    out->fragment_len = 0;
                    state = ST_FRAGMENT;
                }
            } else {
                if (buf_len + 1 < sizeof(buf)) buf[buf_len++] = (char)ch;
            }
            break;

        case ST_FRAGMENT:
            if (ch >= 0) {
                out->fragment_len = (uint16_t)append_pct_char(
                    (uint8_t)ch, ENC_FRAGMENT, out->fragment, out->fragment_len, sizeof(out->fragment) - 1);
            }
            break;
        }
        i++;
    }

    if (!out->has_opaque_path && out->seg_count == 0 && is_special(out)) {
        push_segment(out, "", 0);
    }
    out->valid = true;
    return true;
}

static size_t write_port_dec(int32_t port, char *out, size_t cap) {
    char tmp[8];
    size_t n = 0;
    uint32_t v = (uint32_t)port;
    do {
        tmp[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    } while (v > 0);
    size_t w = 0;
    while (n > 0 && w < cap) out[w++] = tmp[--n];
    return w;
}

size_t url_serialize(const UrlRecord *u, char *out, size_t cap, UrlOffsets *offsets) {
    UrlOffsets off;
    memset(&off, 0, sizeof(off));
    off.port = u->port;
    off.host_type = (uint8_t)u->host.type;
    off.seg_count = (uint8_t)u->seg_count;
    off.valid = u->valid ? 1u : 0u;

    size_t w = 0;
    off.scheme_off = (uint16_t)w;
    size_t n = u->scheme_len < cap - w ? u->scheme_len : cap - w;
    memcpy(out + w, u->scheme, n);
    w += n;
    off.scheme_len = (uint16_t)n;
    if (w < cap) out[w++] = ':';

    if (u->host.type != HOST_NONE) {
        if (w + 2 <= cap) { out[w++] = '/'; out[w++] = '/'; }
        off.auth_off = (uint16_t)w;
        if (u->username_len > 0 || u->password_len > 0) {
            size_t un = u->username_len < cap - w ? u->username_len : cap - w;
            memcpy(out + w, u->username, un);
            w += un;
            if (u->password_len > 0) {
                if (w < cap) out[w++] = ':';
                size_t pn = u->password_len < cap - w ? u->password_len : cap - w;
                memcpy(out + w, u->password, pn);
                w += pn;
            }
            if (w < cap) out[w++] = '@';
        }
        off.auth_len = (uint16_t)(w - off.auth_off);

        off.host_off = (uint16_t)w;
        w += url_serialize_host(&u->host, out + w, cap - w);
        off.host_len = (uint16_t)(w - off.host_off);

        if (u->port >= 0) {
            if (w < cap) out[w++] = ':';
            w += write_port_dec(u->port, out + w, cap - w);
        }
    } else if (!u->has_opaque_path && u->seg_count > 1 && u->seg_len[0] == 0) {
        if (w + 2 <= cap) { out[w++] = '/'; out[w++] = '/'; }
        if (w + 2 <= cap) { out[w++] = '.'; out[w++] = '/'; }
    }

    off.path_off = (uint16_t)w;
    if (u->has_opaque_path) {
        size_t op = u->opaque_path_len < cap - w ? u->opaque_path_len : cap - w;
        memcpy(out + w, u->opaque_path, op);
        w += op;
    } else {
        for (uint16_t i = 0; i < u->seg_count; i++) {
            if (w < cap) out[w++] = '/';
            size_t sl = u->seg_len[i] < cap - w ? u->seg_len[i] : cap - w;
            memcpy(out + w, u->path_pool + u->seg_off[i], sl);
            w += sl;
        }
    }
    off.path_len = (uint16_t)(w - off.path_off);

    if (u->has_query) {
        if (w < cap) out[w++] = '?';
        off.query_off = (uint16_t)w;
        size_t ql = u->query_len < cap - w ? u->query_len : cap - w;
        memcpy(out + w, u->query, ql);
        w += ql;
        off.query_len = (uint16_t)ql;
    }

    if (u->has_fragment) {
        if (w < cap) out[w++] = '#';
        off.frag_off = (uint16_t)w;
        size_t fl = u->fragment_len < cap - w ? u->fragment_len : cap - w;
        memcpy(out + w, u->fragment, fl);
        w += fl;
        off.frag_len = (uint16_t)fl;
    }

    if (w < cap) out[w] = '\0';
    if (offsets) *offsets = off;
    return w;
}
