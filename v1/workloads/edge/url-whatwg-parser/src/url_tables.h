#ifndef URL_TABLES_H
#define URL_TABLES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* Bitmask flags for WHATWG percent-encode sets and character classes */
#define ENC_C0_CONTROL   (1u << 0)
#define ENC_FRAGMENT     (1u << 1)
#define ENC_QUERY        (1u << 2)
#define ENC_SPECIAL_Q    (1u << 3)
#define ENC_PATH         (1u << 4)
#define ENC_USERINFO     (1u << 5)
#define ENC_COMPONENT    (1u << 6)
#define CLS_ALPHA        (1u << 7)
#define CLS_DIGIT        (1u << 8)
#define CLS_HEX          (1u << 9)
#define CLS_SCHEME_CONT  (1u << 10)
#define CLS_FORBIDDEN_H  (1u << 11)
#define CLS_FORBIDDEN_D  (1u << 12)

extern const uint16_t url_char_lut[256];
extern const char url_hex_upper[17];

static inline bool url_is_alpha(uint8_t c) {
    return (url_char_lut[c] & CLS_ALPHA) != 0;
}

static inline bool url_is_digit(uint8_t c) {
    return (url_char_lut[c] & CLS_DIGIT) != 0;
}

static inline bool url_is_hex(uint8_t c) {
    return (url_char_lut[c] & CLS_HEX) != 0;
}

static inline bool url_is_scheme_cont(uint8_t c) {
    return (url_char_lut[c] & CLS_SCHEME_CONT) != 0;
}

static inline bool url_is_c0_or_space(uint8_t c) {
    return c <= 0x20u;
}

static inline bool url_is_tab_or_newline(uint8_t c) {
    return c == 0x09u || c == 0x0Au || c == 0x0Du;
}

static inline uint8_t url_ascii_lower(uint8_t c) {
    return (c >= 'A' && c <= 'Z') ? (uint8_t)(c + 32u) : c;
}

static inline int url_hex_val(uint8_t c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

/* Returns default port for special schemes, -1 for file, -2 if not special */
int32_t url_special_scheme_port(const char *scheme, size_t len);
bool url_is_special_scheme(const char *scheme, size_t len);
bool url_is_windows_drive_letter(const char *s, size_t len);
bool url_is_normalized_windows_drive_letter(const char *s, size_t len);
bool url_is_single_dot_segment(const char *s, size_t len);
bool url_is_double_dot_segment(const char *s, size_t len);

#endif
