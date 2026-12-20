#include "formats.hpp"
#include "re.h"

namespace js2020 {

namespace {

inline bool is_digit(char c) { return c >= '0' && c <= '9'; }
inline bool is_alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
inline bool is_alnum(char c) { return is_alpha(c) || is_digit(c); }
inline bool is_hex(char c) {
    return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

bool parse_ndigits(const char *p, uint32_t n, int &out) {
    int v = 0;
    for (uint32_t i = 0; i < n; ++i) {
        if (!is_digit(p[i])) return false;
        v = v * 10 + (p[i] - '0');
    }
    out = v;
    return true;
}

bool is_leap_year(int y) {
    return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
}

int days_in_month(int y, int m) {
    static const int kDays[12] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (m < 1 || m > 12) return 0;
    if (m == 2 && is_leap_year(y)) return 29;
    return kDays[m - 1];
}

bool check_date_part(const char *p, uint32_t len) {
    if (len != 10 || p[4] != '-' || p[7] != '-') return false;
    int y = 0, m = 0, d = 0;
    if (!parse_ndigits(p, 4, y) || !parse_ndigits(p + 5, 2, m) || !parse_ndigits(p + 8, 2, d))
        return false;
    if (m < 1 || m > 12) return false;
    int maxd = days_in_month(y, m);
    return d >= 1 && d <= maxd;
}

bool check_time_part(const char *p, uint32_t len) {
    if (len < 9 || p[2] != ':' || p[5] != ':') return false;
    int hh = 0, mm = 0, ss = 0;
    if (!parse_ndigits(p, 2, hh) || !parse_ndigits(p + 3, 2, mm) || !parse_ndigits(p + 6, 2, ss))
        return false;
    if (hh > 23 || mm > 59 || ss > 60) return false;
    uint32_t pos = 8;
    if (pos < len && p[pos] == '.') {
        pos++;
        uint32_t frac_start = pos;
        while (pos < len && is_digit(p[pos])) pos++;
        if (pos == frac_start) return false;
    }
    if (pos >= len) return false;
    if (p[pos] == 'Z' || p[pos] == 'z') {
        if (pos + 1 != len) return false;
        if (ss == 60 && !(hh == 23 && mm == 59)) return false;
        return true;
    }
    if (p[pos] == '+' || p[pos] == '-') {
        if (pos + 6 != len || p[pos + 3] != ':') return false;
        int tzh = 0, tzm = 0;
        if (!parse_ndigits(p + pos + 1, 2, tzh) || !parse_ndigits(p + pos + 4, 2, tzm))
            return false;
        if (tzh > 23 || tzm > 59) return false;
        if (ss == 60) {
            int sign = (p[pos] == '+') ? -1 : 1;
            int total_min = hh * 60 + mm + sign * (tzh * 60 + tzm);
            total_min = ((total_min % 1440) + 1440) % 1440;
            if (total_min != 23 * 60 + 59) return false;
        }
        return true;
    }
    return false;
}

bool check_date_time(StrView v) {
    if (v.len < 20) return false;
    if (v.data[10] != 'T' && v.data[10] != 't' && v.data[10] != ' ') return false;
    return check_date_part(v.data, 10) && check_time_part(v.data + 11, v.len - 11);
}

bool check_duration(StrView v) {
    if (v.len < 3 || v.data[0] != 'P') return false;
    uint32_t i = 1;
    bool in_time = false;
    bool saw_any = false;
    bool saw_week = false;
    int last_date_rank = -1;
    int last_time_rank = -1;
    while (i < v.len) {
        if (v.data[i] == 'T') {
            if (in_time || saw_week) return false;
            in_time = true;
            i++;
            if (i >= v.len) return false;
            continue;
        }
        uint32_t start = i;
        while (i < v.len && is_digit(v.data[i])) i++;
        if (i == start || i >= v.len) return false;
        char unit = v.data[i++];
        saw_any = true;
        if (!in_time) {
            int rank = -1;
            if (unit == 'Y') rank = 0;
            else if (unit == 'M') rank = 1;
            else if (unit == 'D') rank = 2;
            else if (unit == 'W') {
                if (last_date_rank != -1 || i != v.len) return false;
                saw_week = true;
                continue;
            } else {
                return false;
            }
            if (rank <= last_date_rank) return false;
            last_date_rank = rank;
        } else {
            int rank = -1;
            if (unit == 'H') rank = 0;
            else if (unit == 'M') rank = 1;
            else if (unit == 'S') rank = 2;
            else return false;
            if (rank <= last_time_rank) return false;
            last_time_rank = rank;
        }
    }
    return saw_any;
}

bool check_hostname(StrView v) {
    if (v.len == 0 || v.len > 253) return false;
    uint32_t len = v.len;
    if (v.data[len - 1] == '.') len--;
    if (len == 0) return false;
    uint32_t label_len = 0;
    for (uint32_t i = 0; i < len; ++i) {
        char c = v.data[i];
        if (c == '.') {
            if (label_len == 0 || label_len > 63 || v.data[i - 1] == '-') return false;
            label_len = 0;
        } else {
            if (label_len == 0 && c == '-') return false;
            if (!is_alnum(c) && c != '-') return false;
            label_len++;
            if (label_len > 63) return false;
        }
    }
    if (label_len == 0 || v.data[len - 1] == '-') return false;
    return true;
}

bool check_ipv4_slice(const char *p, uint32_t len) {
    if (len < 7 || len > 15) return false;
    int octets = 0;
    uint32_t i = 0;
    while (i < len) {
        if (octets >= 4) return false;
        uint32_t start = i;
        int val = 0;
        while (i < len && is_digit(p[i])) {
            val = val * 10 + (p[i] - '0');
            if (val > 255) return false;
            i++;
        }
        uint32_t dlen = i - start;
        if (dlen == 0 || dlen > 3) return false;
        if (dlen > 1 && p[start] == '0') return false;
        octets++;
        if (i < len) {
            if (p[i] != '.') return false;
            i++;
            if (i == len) return false;
        }
    }
    return octets == 4;
}

bool check_ipv6(StrView v) {
    if (v.len < 2 || v.len > 45) return false;
    bool seen_double = false;
    int groups = 0;
    uint32_t i = 0;
    if (v.data[0] == ':') {
        if (v.len < 2 || v.data[1] != ':') return false;
        seen_double = true;
        i = 2;
        if (i == v.len) return true;
    }
    while (i < v.len) {
        // Check embedded IPv4 tail
        bool has_dot = false;
        for (uint32_t k = i; k < v.len; ++k) {
            if (v.data[k] == '.') {
                has_dot = true;
                break;
            }
            if (v.data[k] == ':') break;
        }
        if (has_dot) {
            if (!check_ipv4_slice(v.data + i, v.len - i)) return false;
            groups += 2;
            i = v.len;
            break;
        }
        uint32_t start = i;
        while (i < v.len && is_hex(v.data[i])) i++;
        uint32_t hlen = i - start;
        if (hlen == 0 || hlen > 4) return false;
        groups++;
        if (groups > 8) return false;
        if (i < v.len) {
            if (v.data[i] != ':') return false;
            i++;
            if (i == v.len) return false;
            if (v.data[i] == ':') {
                if (seen_double) return false;
                seen_double = true;
                i++;
                if (i == v.len) break;
            }
        }
    }
    return seen_double ? (groups < 8) : (groups == 8);
}

bool check_email(StrView v) {
    if (v.len < 3 || v.len > 254) return false;
    uint32_t at = v.len;
    for (uint32_t i = 0; i < v.len; ++i) {
        if (v.data[i] == '@') {
            if (at != v.len) return false;
            at = i;
        }
    }
    if (at == 0 || at == v.len || at + 1 >= v.len || at > 64) return false;
    // Validate local part
    if (v.data[0] == '.' || v.data[at - 1] == '.') return false;
    for (uint32_t i = 0; i < at; ++i) {
        char c = v.data[i];
        if (c == '.' && i + 1 < at && v.data[i + 1] == '.') return false;
        bool ok = is_alnum(c) || c == '.' || c == '_' || c == '-' || c == '+' || c == '%';
        if (!ok) return false;
    }
    StrView domain(v.data + at + 1, v.len - at - 1);
    if (domain.len >= 3 && domain.data[0] == '[' && domain.data[domain.len - 1] == ']') {
        StrView inner(domain.data + 1, domain.len - 2);
        return check_ipv4_slice(inner.data, inner.len) || check_ipv6(inner);
    }
    return check_hostname(domain);
}

bool check_uuid(StrView v) {
    if (v.len != 36) return false;
    for (uint32_t i = 0; i < 36; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (v.data[i] != '-') return false;
        } else {
            if (!is_hex(v.data[i])) return false;
        }
    }
    return true;
}

bool is_uri_char(char c) {
    if (is_alnum(c)) return true;
    switch (c) {
        case '-': case '.': case '_': case '~':
        case ':': case '/': case '?': case '#':
        case '[': case ']': case '@': case '!':
        case '$': case '&': case '\'': case '(':
        case ')': case '*': case '+': case ',':
        case ';': case '=': case '%':
            return true;
        default:
            return false;
    }
}

bool check_uri(StrView v, bool require_scheme) {
    if (v.len == 0) return !require_scheme;
    uint32_t i = 0;
    bool has_scheme = false;
    if (is_alpha(v.data[0])) {
        uint32_t j = 1;
        while (j < v.len && (is_alnum(v.data[j]) || v.data[j] == '+' || v.data[j] == '-' || v.data[j] == '.')) {
            j++;
        }
        if (j < v.len && v.data[j] == ':') {
            has_scheme = true;
            i = j + 1;
        }
    }
    if (require_scheme && !has_scheme) return false;
    for (; i < v.len; ++i) {
        char c = v.data[i];
        if (c == '%') {
            if (i + 2 >= v.len || !is_hex(v.data[i + 1]) || !is_hex(v.data[i + 2])) return false;
            i += 2;
        } else if (!is_uri_char(c)) {
            return false;
        }
    }
    return true;
}

bool check_json_pointer(StrView v) {
    if (v.len == 0) return true;
    if (v.data[0] != '/') return false;
    for (uint32_t i = 1; i < v.len; ++i) {
        if (v.data[i] == '~') {
            if (i + 1 >= v.len) return false;
            if (v.data[i + 1] != '0' && v.data[i + 1] != '1') return false;
            i++;
        }
    }
    return true;
}

bool check_regex(StrView v) {
    if (v.len == 0) return true;
    int depth = 0;
    bool in_class = false;
    for (uint32_t i = 0; i < v.len; ++i) {
        char c = v.data[i];
        if (c == '\\') {
            if (i + 1 >= v.len) return false;
            i++;
            continue;
        }
        if (in_class) {
            if (c == ']') in_class = false;
            continue;
        }
        if (c == '[') in_class = true;
        else if (c == '(') depth++;
        else if (c == ')') {
            depth--;
            if (depth < 0) return false;
        }
    }
    if (in_class || depth != 0) return false;
    // Also exercise tiny-regex-c compilation on bounded pattern
    if (v.len < 120) {
        char buf[128];
        memcpy(buf, v.data, v.len);
        buf[v.len] = '\0';
        return re_compile(buf) != nullptr;
    }
    return true;
}

} // namespace

FormatKind parse_format_kind(StrView name) {
    if (name.equals_cstr("date-time")) return FormatKind::DateTime;
    if (name.equals_cstr("date")) return FormatKind::Date;
    if (name.equals_cstr("time")) return FormatKind::Time;
    if (name.equals_cstr("duration")) return FormatKind::Duration;
    if (name.equals_cstr("email")) return FormatKind::Email;
    if (name.equals_cstr("hostname")) return FormatKind::Hostname;
    if (name.equals_cstr("ipv4")) return FormatKind::Ipv4;
    if (name.equals_cstr("ipv6")) return FormatKind::Ipv6;
    if (name.equals_cstr("uuid")) return FormatKind::Uuid;
    if (name.equals_cstr("uri")) return FormatKind::Uri;
    if (name.equals_cstr("uri-reference")) return FormatKind::UriReference;
    if (name.equals_cstr("json-pointer")) return FormatKind::JsonPointer;
    if (name.equals_cstr("regex")) return FormatKind::Regex;
    return FormatKind::Unknown;
}

bool validate_format(FormatKind kind, StrView value) {
    switch (kind) {
        case FormatKind::None:
        case FormatKind::Unknown:
            return true;
        case FormatKind::DateTime:
            return check_date_time(value);
        case FormatKind::Date:
            return check_date_part(value.data, value.len);
        case FormatKind::Time:
            return check_time_part(value.data, value.len);
        case FormatKind::Duration:
            return check_duration(value);
        case FormatKind::Email:
            return check_email(value);
        case FormatKind::Hostname:
            return check_hostname(value);
        case FormatKind::Ipv4:
            return check_ipv4_slice(value.data, value.len);
        case FormatKind::Ipv6:
            return check_ipv6(value);
        case FormatKind::Uuid:
            return check_uuid(value);
        case FormatKind::Uri:
            return check_uri(value, true);
        case FormatKind::UriReference:
            return check_uri(value, false);
        case FormatKind::JsonPointer:
            return check_json_pointer(value);
        case FormatKind::Regex:
            return check_regex(value);
    }
    return true;
}

uint32_t utf8_codepoint_len(StrView s) {
    uint32_t count = 0;
    for (uint32_t i = 0; i < s.len; ++i) {
        uint8_t b = static_cast<uint8_t>(s.data[i]);
        if ((b & 0xC0u) != 0x80u) count++;
    }
    return count;
}

} // namespace js2020
