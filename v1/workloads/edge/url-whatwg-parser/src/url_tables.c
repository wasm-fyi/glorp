#include "url_tables.h"
#include "string.h"

const char url_hex_upper[17] = "0123456789ABCDEF";

/*
 * Generate the 256-entry WHATWG URL LUT cleanly with static rules
 * matching https://url.spec.whatwg.org/#percent-encoded-bytes
 */
static uint16_t compute_lut_entry(uint8_t c) {
    uint16_t f = 0;
    bool is_alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
    bool is_digit = (c >= '0' && c <= '9');
    bool is_hex   = is_digit || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
    bool is_alnum = is_alpha || is_digit;

    if (is_alpha) f |= CLS_ALPHA;
    if (is_digit) f |= CLS_DIGIT;
    if (is_hex)   f |= CLS_HEX;
    if (is_alnum || c == '+' || c == '-' || c == '.') f |= CLS_SCHEME_CONT;

    /* C0 control percent-encode set: C0 controls (<= 0x1F) and > 0x7E */
    bool c0 = (c <= 0x1Fu || c > 0x7Eu);
    if (c0) f |= ENC_C0_CONTROL;

    /* Fragment: C0 + space, '"', '<', '>', '`' */
    bool frag = c0 || c == ' ' || c == '"' || c == '<' || c == '>' || c == '`';
    if (frag) f |= ENC_FRAGMENT;

    /* Query: C0 + space, '"', '#', '<', '>' */
    bool qry = c0 || c == ' ' || c == '"' || c == '#' || c == '<' || c == '>';
    if (qry) f |= ENC_QUERY;

    /* Special-query: query + '\'' */
    bool sqry = qry || c == '\'';
    if (sqry) f |= ENC_SPECIAL_Q;

    /* Path: query + '?', '`', '{', '}' */
    bool pth = qry || c == '?' || c == '`' || c == '{' || c == '}';
    if (pth) f |= ENC_PATH;

    /* Userinfo: path + '/', ':', ';', '=', '@', '[', '\\', ']', '^', '|' */
    bool uinfo = pth || c == '/' || c == ':' || c == ';' || c == '=' ||
                 c == '@' || c == '[' || c == '\\' || c == ']' || c == '^' || c == '|';
    if (uinfo) f |= ENC_USERINFO;

    /* Component: userinfo + '$', '%', '&', '+', ',' */
    bool comp = uinfo || c == '$' || c == '%' || c == '&' || c == '+' || c == ',';
    if (comp) f |= ENC_COMPONENT;

    /* Forbidden host code points: 0x00, tab, LF, CR, space, '#', '/', ':', '<', '>', '?', '@', '[', '\\', ']', '^', '|' */
    if (c == 0x00u || c == 0x09u || c == 0x0Au || c == 0x0Du || c == ' ' ||
        c == '#' || c == '/' || c == ':' || c == '<' || c == '>' ||
        c == '?' || c == '@' || c == '[' || c == '\\' || c == ']' ||
        c == '^' || c == '|') {
        f |= CLS_FORBIDDEN_H | CLS_FORBIDDEN_D;
    }
    /* Forbidden domain code points additionally include C0 controls, '%', 0x7F */
    if (c <= 0x1Fu || c == '%' || c == 0x7Fu) {
        f |= CLS_FORBIDDEN_D;
    }
    return f;
}

/* Built lazily or statically: let's expand via macro so it sits in .rodata! */
#define R1(x) \
    ((uint16_t)( \
        (((x) <= 0x1Fu || (x) > 0x7Eu) ? ENC_C0_CONTROL : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='<' || (x)=='>' || (x)=='`') ? ENC_FRAGMENT : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='#' || (x)=='<' || (x)=='>') ? ENC_QUERY : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='#' || (x)=='<' || (x)=='>' || (x)=='\'') ? ENC_SPECIAL_Q : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='#' || (x)=='<' || (x)=='>' || (x)=='?' || (x)=='`' || (x)=='{' || (x)=='}') ? ENC_PATH : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='#' || (x)=='<' || (x)=='>' || (x)=='?' || (x)=='`' || (x)=='{' || (x)=='}' || (x)=='/' || (x)==':' || (x)==';' || (x)=='=' || (x)=='@' || (x)=='[' || (x)=='\\' || (x)==']' || (x)=='^' || (x)=='|') ? ENC_USERINFO : 0u) | \
        (((x) <= 0x1Fu || (x) > 0x7Eu || (x)==' ' || (x)=='"' || (x)=='#' || (x)=='<' || (x)=='>' || (x)=='?' || (x)=='`' || (x)=='{' || (x)=='}' || (x)=='/' || (x)==':' || (x)==';' || (x)=='=' || (x)=='@' || (x)=='[' || (x)=='\\' || (x)==']' || (x)=='^' || (x)=='|' || (x)=='$' || (x)=='%' || (x)=='&' || (x)=='+' || (x)==',') ? ENC_COMPONENT : 0u) | \
        ((((x)>='a'&&(x)<='z')||((x)>='A'&&(x)<='Z')) ? CLS_ALPHA : 0u) | \
        (((x)>='0'&&(x)<='9') ? CLS_DIGIT : 0u) | \
        ((((x)>='0'&&(x)<='9')||((x)>='a'&&(x)<='f')||((x)>='A'&&(x)<='F')) ? CLS_HEX : 0u) | \
        ((((x)>='a'&&(x)<='z')||((x)>='A'&&(x)<='Z')||((x)>='0'&&(x)<='9')||(x)=='+'||(x)=='-'||(x)=='.') ? CLS_SCHEME_CONT : 0u) | \
        (((x)==0||(x)==9||(x)==10||(x)==13||(x)==' '||(x)=='#'||(x)=='/'||(x)==':'||(x)=='<'||(x)=='>'||(x)=='?'||(x)=='@'||(x)=='['||(x)=='\\'||(x)==']'||(x)=='^'||(x)=='|') ? CLS_FORBIDDEN_H : 0u) | \
        (((x)<=0x1Fu||(x)==0x7Fu||(x)=='%'||(x)==' '||(x)=='#'||(x)=='/'||(x)==':'||(x)=='<'||(x)=='>'||(x)=='?'||(x)=='@'||(x)=='['||(x)=='\\'||(x)==']'||(x)=='^'||(x)=='|') ? CLS_FORBIDDEN_D : 0u) \
    ))

#define R4(x)  R1(x), R1((x)+1), R1((x)+2), R1((x)+3)
#define R16(x) R4(x), R4((x)+4), R4((x)+8), R4((x)+12)
#define R64(x) R16(x), R16((x)+16), R16((x)+32), R16((x)+48)

const uint16_t url_char_lut[256] = {
    R64(0), R64(64), R64(128), R64(192)
};

int32_t url_special_scheme_port(const char *scheme, size_t len) {
    (void)compute_lut_entry;
    if (len == 2 && memcmp(scheme, "ws", 2) == 0) return 80;
    if (len == 3) {
        if (memcmp(scheme, "wss", 3) == 0) return 443;
        if (memcmp(scheme, "ftp", 3) == 0) return 21;
    }
    if (len == 4) {
        if (memcmp(scheme, "http", 4) == 0) return 80;
        if (memcmp(scheme, "file", 4) == 0) return -1;
    }
    if (len == 5 && memcmp(scheme, "https", 5) == 0) return 443;
    return -2;
}

bool url_is_special_scheme(const char *scheme, size_t len) {
    return url_special_scheme_port(scheme, len) != -2;
}

bool url_is_windows_drive_letter(const char *s, size_t len) {
    return len == 2 && url_is_alpha((uint8_t)s[0]) && (s[1] == ':' || s[1] == '|');
}

bool url_is_normalized_windows_drive_letter(const char *s, size_t len) {
    return len == 2 && url_is_alpha((uint8_t)s[0]) && s[1] == ':';
}

bool url_is_single_dot_segment(const char *s, size_t len) {
    if (len == 1 && s[0] == '.') return true;
    if (len == 3 && s[0] == '%' && s[1] == '2' && (s[2] == 'e' || s[2] == 'E')) return true;
    return false;
}

static bool match_dot_at(const char *s, size_t len, size_t *consumed) {
    if (*consumed < len && s[*consumed] == '.') {
        *consumed += 1;
        return true;
    }
    if (*consumed + 3 <= len && s[*consumed] == '%' && s[*consumed + 1] == '2' &&
        (s[*consumed + 2] == 'e' || s[*consumed + 2] == 'E')) {
        *consumed += 3;
        return true;
    }
    return false;
}

bool url_is_double_dot_segment(const char *s, size_t len) {
    size_t pos = 0;
    if (!match_dot_at(s, len, &pos)) return false;
    if (!match_dot_at(s, len, &pos)) return false;
    return pos == len;
}
