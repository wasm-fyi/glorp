#include "ip_cidr.hpp"

namespace {

inline bool isDigit(char c) { return c >= '0' && c <= '9'; }

inline int hexVal(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

bool parseStrictIpv4(const char *s, size_t len, uint8_t out[4]) {
    if (len == 0) return false;
    size_t i = 0;
    for (int oct = 0; oct < 4; oct++) {
        if (oct > 0) {
            if (i >= len || s[i] != '.') return false;
            i++;
        }
        if (i >= len || !isDigit(s[i])) return false;
        if (s[i] == '0' && i + 1 < len && isDigit(s[i + 1])) return false; // no leading zeros
        uint32_t val = 0;
        size_t digits = 0;
        while (i < len && isDigit(s[i])) {
            val = val * 10 + static_cast<uint32_t>(s[i] - '0');
            if (val > 255) return false;
            i++;
            digits++;
        }
        if (digits == 0 || digits > 3) return false;
        out[oct] = static_cast<uint8_t>(val);
    }
    return i == len;
}

bool parsePrefixLen(const char *s, size_t len, uint8_t max_bits, uint8_t &out) {
    if (len == 0 || len > 3) return false;
    if (s[0] == '0' && len > 1) return false;
    uint32_t v = 0;
    for (size_t i = 0; i < len; i++) {
        if (!isDigit(s[i])) return false;
        v = v * 10 + static_cast<uint32_t>(s[i] - '0');
    }
    if (v > max_bits) return false;
    out = static_cast<uint8_t>(v);
    return true;
}

bool parseHextet(const char *s, size_t len, uint16_t &out) {
    if (len == 0 || len > 4) return false;
    uint32_t v = 0;
    for (size_t i = 0; i < len; i++) {
        int hv = hexVal(s[i]);
        if (hv < 0) return false;
        v = (v << 4) | static_cast<uint32_t>(hv);
    }
    out = static_cast<uint16_t>(v);
    return true;
}

bool parseStrictIpv6(const char *s, size_t len, uint8_t out[16]) {
    if (len < 2) return false;

    // Pass 1: find "::" (must be at most one), validate characters & locate embedded IPv4
    size_t dc_pos = len;
    for (size_t i = 0; i + 1 < len; i++) {
        if (s[i] == ':' && s[i + 1] == ':') {
            if (dc_pos != len) return false; // multiple "::"
            dc_pos = i;
            if (i + 2 < len && s[i + 2] == ':') return false; // ":::"
        }
    }

    auto parseSide = [](const char *part, size_t plen, bool allow_v4,
                        uint16_t *hextets, size_t &count, size_t max_count) -> bool {
        count = 0;
        if (plen == 0) return true;
        size_t start = 0;
        while (start < plen) {
            size_t colon = start;
            bool has_dot = false;
            while (colon < plen && part[colon] != ':') {
                if (part[colon] == '.') has_dot = true;
                colon++;
            }
            size_t seg_len = colon - start;
            if (has_dot) {
                if (!allow_v4 || colon != plen) return false; // IPv4 must be last segment
                uint8_t v4[4];
                if (!parseStrictIpv4(part + start, seg_len, v4)) return false;
                if (count + 2 > max_count) return false;
                hextets[count++] = static_cast<uint16_t>((v4[0] << 8) | v4[1]);
                hextets[count++] = static_cast<uint16_t>((v4[2] << 8) | v4[3]);
                return true;
            }
            uint16_t hx = 0;
            if (!parseHextet(part + start, seg_len, hx)) return false;
            if (count >= max_count) return false;
            hextets[count++] = hx;
            if (colon == plen) break;
            if (colon + 1 == plen) return false; // trailing single ':'
            start = colon + 1;
        }
        return true;
    };

    uint16_t left[8] = {};
    uint16_t right[8] = {};
    size_t left_n = 0;
    size_t right_n = 0;

    if (dc_pos == len) {
        if (!parseSide(s, len, true, left, left_n, 8)) return false;
        if (left_n != 8) return false;
    } else {
        if (dc_pos > 0 && s[dc_pos - 1] == ':') return false;
        if (!parseSide(s, dc_pos, false, left, left_n, 8)) return false;
        size_t r_start = dc_pos + 2;
        if (!parseSide(s + r_start, len - r_start, true, right, right_n, 8)) return false;
        if (left_n + right_n >= 8) return false; // "::" must compress at least 1 hextet
    }

    // Pass 2: assemble 8 hextets into 16 big-endian bytes
    uint16_t full[8] = {};
    for (size_t i = 0; i < left_n; i++) full[i] = left[i];
    size_t zero_count = 8 - left_n - right_n;
    for (size_t i = 0; i < right_n; i++) full[left_n + zero_count + i] = right[i];

    for (size_t i = 0; i < 8; i++) {
        out[i * 2] = static_cast<uint8_t>(full[i] >> 8);
        out[i * 2 + 1] = static_cast<uint8_t>(full[i] & 0xFF);
    }
    return true;
}

size_t writeDecU8(uint8_t v, char *out) {
    if (v >= 100) {
        out[0] = static_cast<char>('0' + v / 100);
        out[1] = static_cast<char>('0' + (v / 10) % 10);
        out[2] = static_cast<char>('0' + v % 10);
        return 3;
    } else if (v >= 10) {
        out[0] = static_cast<char>('0' + v / 10);
        out[1] = static_cast<char>('0' + v % 10);
        return 2;
    } else {
        out[0] = static_cast<char>('0' + v);
        return 1;
    }
}

size_t writeHex16(uint16_t v, char *out) {
    static constexpr char HEX[] = "0123456789abcdef";
    char tmp[4];
    size_t n = 0;
    do {
        tmp[n++] = HEX[v & 0xF];
        v >>= 4;
    } while (v != 0);
    for (size_t i = 0; i < n; i++) out[i] = tmp[n - 1 - i];
    return n;
}

} // namespace

IpCidr parseIpOrCidr(const char *s, size_t len) {
    IpCidr res{};
    if (!s || len == 0) return res;

    size_t slash = len;
    for (size_t i = 0; i < len; i++) {
        if (s[i] == '/') {
            if (slash != len) return res; // multiple '/'
            slash = i;
        }
    }

    size_t addr_len = slash;
    bool has_colon = false;
    for (size_t i = 0; i < addr_len; i++) {
        if (s[i] == ':') {
            has_colon = true;
            break;
        }
    }

    if (has_colon) {
        if (!parseStrictIpv6(s, addr_len, res.bytes)) return res;
        res.version = IpVersion::V6;
        if (slash != len) {
            uint8_t plen = 0;
            if (!parsePrefixLen(s + slash + 1, len - slash - 1, 128, plen)) return res;
            res.prefix_len = plen;
            res.has_cidr = true;
        } else {
            res.prefix_len = 128;
        }
        res.valid = true;
        return res;
    } else {
        if (!parseStrictIpv4(s, addr_len, res.bytes)) return res;
        res.version = IpVersion::V4;
        if (slash != len) {
            uint8_t plen = 0;
            if (!parsePrefixLen(s + slash + 1, len - slash - 1, 32, plen)) return res;
            res.prefix_len = plen;
            res.has_cidr = true;
        } else {
            res.prefix_len = 32;
        }
        res.valid = true;
        return res;
    }
}

size_t formatCanonicalRfc5952(const IpCidr &ip, char *out, size_t out_cap) {
    if (!ip.valid || out_cap < 64) return 0;
    size_t pos = 0;

    if (ip.version == IpVersion::V4) {
        for (int i = 0; i < 4; i++) {
            if (i > 0) out[pos++] = '.';
            pos += writeDecU8(ip.bytes[i], out + pos);
        }
    } else if (ip.version == IpVersion::V6) {
        uint16_t h[8];
        for (int i = 0; i < 8; i++) {
            h[i] = static_cast<uint16_t>((ip.bytes[i * 2] << 8) | ip.bytes[i * 2 + 1]);
        }

        // Check IPv4-mapped IPv6 (::ffff:0:0/96)
        bool v4_mapped = (h[0] == 0 && h[1] == 0 && h[2] == 0 && h[3] == 0 && h[4] == 0 && h[5] == 0xFFFF);
        if (v4_mapped) {
            const char *pfx = "::ffff:";
            for (int i = 0; i < 7; i++) out[pos++] = pfx[i];
            for (int i = 12; i < 16; i++) {
                if (i > 12) out[pos++] = '.';
                pos += writeDecU8(ip.bytes[i], out + pos);
            }
        } else {
            // RFC 5952 §4.2: longest run of consecutive zero hextets >= 2, tie-break leftmost
            int best_start = -1;
            int best_len = 0;
            int cur_start = -1;
            int cur_len = 0;
            for (int i = 0; i < 8; i++) {
                if (h[i] == 0) {
                    if (cur_start < 0) cur_start = i;
                    cur_len++;
                    if (cur_len > best_len) {
                        best_len = cur_len;
                        best_start = cur_start;
                    }
                } else {
                    cur_start = -1;
                    cur_len = 0;
                }
            }
            if (best_len < 2) {
                best_start = -1;
                best_len = 0;
            }

            for (int i = 0; i < 8; i++) {
                if (i == best_start) {
                    out[pos++] = ':';
                    out[pos++] = ':';
                    i += best_len - 1;
                    continue;
                }
                if (i > 0 && !(best_start >= 0 && i == best_start + best_len)) {
                    out[pos++] = ':';
                }
                pos += writeHex16(h[i], out + pos);
            }
        }
    }

    if (ip.has_cidr) {
        out[pos++] = '/';
        pos += writeDecU8(ip.prefix_len, out + pos);
    }
    out[pos] = '\0';
    return pos;
}

IpCidr maskToNetwork(const IpCidr &cidr) {
    IpCidr out = cidr;
    if (!cidr.valid) return out;
    size_t total_bytes = (cidr.version == IpVersion::V4) ? 4 : 16;
    uint8_t rem = cidr.prefix_len;
    for (size_t i = 0; i < total_bytes; i++) {
        if (rem >= 8) {
            rem -= 8;
        } else if (rem > 0) {
            uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - rem));
            out.bytes[i] &= mask;
            rem = 0;
        } else {
            out.bytes[i] = 0;
        }
    }
    return out;
}

bool cidrContains(const IpCidr &net, const IpCidr &addr) {
    if (!net.valid || !addr.valid || net.version != addr.version) return false;
    uint8_t full_bytes = net.prefix_len / 8;
    uint8_t rem_bits = net.prefix_len % 8;
    for (uint8_t i = 0; i < full_bytes; i++) {
        if (net.bytes[i] != addr.bytes[i]) return false;
    }
    if (rem_bits > 0) {
        uint8_t mask = static_cast<uint8_t>(0xFFu << (8u - rem_bits));
        if ((net.bytes[full_bytes] & mask) != (addr.bytes[full_bytes] & mask)) return false;
    }
    return true;
}
