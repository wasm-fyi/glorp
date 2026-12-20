module proxy_proto;
import crc32c;

const usz MAX_TLVS = 16;

// v2 protocol constants
const char PP2_CMD_LOCAL = 0x00;
const char PP2_CMD_PROXY = 0x01;

const char PP2_FAM_UNSPEC = 0x00;
const char PP2_FAM_INET   = 0x10;
const char PP2_FAM_INET6  = 0x20;
const char PP2_FAM_UNIX   = 0x30;

const char PP2_TRANS_UNSPEC = 0x00;
const char PP2_TRANS_STREAM = 0x01;
const char PP2_TRANS_DGRAM  = 0x02;

const char PP2_TYPE_ALPN      = 0x01;
const char PP2_TYPE_AUTHORITY = 0x02;
const char PP2_TYPE_CRC32C    = 0x03;
const char PP2_TYPE_NOOP      = 0x04;
const char PP2_TYPE_UNIQUE_ID = 0x05;
const char PP2_TYPE_SSL       = 0x20;
const char PP2_SUBTYPE_SSL_VERSION = 0x21;
const char PP2_SUBTYPE_SSL_CN      = 0x22;
const char PP2_SUBTYPE_SSL_CIPHER  = 0x23;
const char PP2_SUBTYPE_SSL_SIG_ALG = 0x24;
const char PP2_SUBTYPE_SSL_KEY_ALG = 0x25;
const char PP2_TYPE_NETNS     = 0x30;

enum PpError : char {
    OK,
    NEED_MORE,
    BAD_SIGNATURE,
    BAD_V1_SYNTAX,
    BAD_ADDRESS,
    BAD_PORT,
    TRUNCATED_TLV,
    BAD_CRC32C,
    TOO_MANY_TLVS,
}

struct TlvView {
    char type;
    ushort offset;
    ushort len;
}

struct SslInfo {
    bool present;
    char client_flags;
    uint verify_res;
    ushort version_off;
    ushort version_len;
    ushort cn_off;
    ushort cn_len;
    ushort cipher_off;
    ushort cipher_len;
}

struct ProxyHeaderView {
    char version;       // 1 or 2
    char command;       // LOCAL=0, PROXY=1
    char family;        // 0=UNSPEC, 1=INET4, 2=INET6, 3=UNIX
    char transport;     // 0=UNSPEC, 1=STREAM, 2=DGRAM
    char[16] src_ip;
    char[16] dst_ip;
    ushort src_port;
    ushort dst_port;
    ushort header_len;
    ushort tlv_count;
    TlvView[MAX_TLVS] tlvs;
    ushort authority_idx;
    ushort alpn_idx;
    ushort unique_id_idx;
    bool has_authority;
    bool has_alpn;
    bool has_unique_id;
    bool has_crc32c;
    bool crc32c_valid;
    SslInfo ssl;
}

fn ushort read_u16_be(char* p) {
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_u32_be(char* p) {
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn bool is_v2_signature(char* buf, usz len) {
    if (len < 12) return false;
    char[12] sig = { 0x0d, 0x0a, 0x0d, 0x0a, 0x00, 0x0d, 0x0a, 0x51, 0x55, 0x49, 0x54, 0x0a };
    for (usz i = 0; i < 12; i++) {
        if (buf[i] != sig[i]) return false;
    }
    return true;
}

fn bool parse_uint_range(char* s, usz len, uint max_val, uint* out_val) {
    if (len == 0 || len > 5) return false;
    if (len > 1 && s[0] == '0') return false;
    uint acc = 0;
    for (usz i = 0; i < len; i++) {
        char c = s[i];
        if (c < '0' || c > '9') return false;
        acc = acc * 10 + (uint)(c - '0');
        if (acc > max_val) return false;
    }
    *out_val = acc;
    return true;
}

fn bool parse_ipv4_text(char* s, usz len, char* out4) {
    usz start = 0;
    int octet = 0;
    for (usz i = 0; i <= len; i++) {
        if (i == len || s[i] == '.') {
            if (octet >= 4) return false;
            uint v = 0;
            if (!parse_uint_range(s + start, i - start, 255, &v)) return false;
            out4[octet] = (char)v;
            octet++;
            start = i + 1;
        }
    }
    return octet == 4;
}

fn int hex_val(char c) {
    if (c >= '0' && c <= '9') return (int)(c - '0');
    if (c >= 'a' && c <= 'f') return 10 + (int)(c - 'a');
    if (c >= 'A' && c <= 'F') return 10 + (int)(c - 'A');
    return -1;
}

fn bool parse_ipv6_text(char* s, usz len, char* out16) {
    if (len < 2) return false;
    ushort[8] groups;
    for (int i = 0; i < 8; i++) groups[i] = 0;

    int dbl_idx = -1;
    int g_idx = 0;
    usz i = 0;

    while (i < len) {
        if (s[i] == ':') {
            if (i + 1 < len && s[i + 1] == ':') {
                if (dbl_idx != -1) return false;
                dbl_idx = g_idx;
                i += 2;
                if (i == len) break;
                continue;
            }
            if (i == 0) return false;
            i++;
            continue;
        }
        uint val = 0;
        int digits = 0;
        while (i < len && s[i] != ':') {
            int hv = hex_val(s[i]);
            if (hv < 0 || digits >= 4) return false;
            val = (val << 4) | (uint)hv;
            digits++;
            i++;
        }
        if (digits == 0 || g_idx >= 8) return false;
        groups[g_idx++] = (ushort)val;
    }

    if (dbl_idx == -1) {
        if (g_idx != 8) return false;
    } else {
        int tail = g_idx - dbl_idx;
        int zeros = 8 - g_idx;
        if (zeros < 1) return false;
        for (int k = tail - 1; k >= 0; k--) {
            groups[dbl_idx + zeros + k] = groups[dbl_idx + k];
        }
        for (int k = 0; k < zeros; k++) {
            groups[dbl_idx + k] = 0;
        }
    }

    for (int k = 0; k < 8; k++) {
        out16[k * 2] = (char)(groups[k] >> 8);
        out16[k * 2 + 1] = (char)(groups[k] & 0xff);
    }
    return true;
}

fn PpError parse_v1(char* buf, usz len, ProxyHeaderView* out) {
    // Find CRLF within 107 bytes
    usz crlf = 0;
    bool found = false;
    usz limit = len < 108 ? len : 108;
    for (usz i = 0; i + 1 < limit; i++) {
        if (buf[i] == '\r' && buf[i + 1] == '\n') {
            crlf = i;
            found = true;
            break;
        }
    }
    if (!found) return len < 108 ? PpError.NEED_MORE : PpError.BAD_V1_SYNTAX;

    // Must start with "PROXY "
    char[6] prefix = { 'P', 'R', 'O', 'X', 'Y', ' ' };
    if (crlf < 6) return PpError.BAD_V1_SYNTAX;
    for (usz i = 0; i < 6; i++) {
        if (buf[i] != prefix[i]) return PpError.BAD_V1_SYNTAX;
    }

    out.version = 1;
    out.header_len = (ushort)(crlf + 2);
    out.command = PP2_CMD_PROXY;
    out.transport = PP2_TRANS_STREAM;

    // Split tokens after "PROXY "
    usz[5] tok_off;
    usz[5] tok_len;
    int n_tok = 0;
    usz pos = 6;
    while (pos <= crlf) {
        usz start = pos;
        while (pos < crlf && buf[pos] != ' ') pos++;
        if (pos == start) return PpError.BAD_V1_SYNTAX; // double space
        if (n_tok >= 5) return PpError.BAD_V1_SYNTAX;
        tok_off[n_tok] = start;
        tok_len[n_tok] = pos - start;
        n_tok++;
        if (pos == crlf) break;
        pos++; // skip single space
    }

    if (n_tok == 1 && tok_len[0] == 7) {
        char[7] unk = { 'U', 'N', 'K', 'N', 'O', 'W', 'N' };
        bool eq = true;
        for (usz i = 0; i < 7; i++) {
            if (buf[tok_off[0] + i] != unk[i]) { eq = false; break; }
        }
        if (eq) {
            out.family = 0;
            out.transport = 0;
            return PpError.OK;
        }
    }
    if (n_tok != 5 || tok_len[0] != 4) return PpError.BAD_V1_SYNTAX;

    bool is_tcp4 = buf[tok_off[0]] == 'T' && buf[tok_off[0] + 1] == 'C' && buf[tok_off[0] + 2] == 'P' && buf[tok_off[0] + 3] == '4';
    bool is_tcp6 = buf[tok_off[0]] == 'T' && buf[tok_off[0] + 1] == 'C' && buf[tok_off[0] + 2] == 'P' && buf[tok_off[0] + 3] == '6';
    if (!is_tcp4 && !is_tcp6) return PpError.BAD_V1_SYNTAX;

    if (is_tcp4) {
        out.family = 1;
        if (!parse_ipv4_text(buf + tok_off[1], tok_len[1], &out.src_ip[0])) return PpError.BAD_ADDRESS;
        if (!parse_ipv4_text(buf + tok_off[2], tok_len[2], &out.dst_ip[0])) return PpError.BAD_ADDRESS;
    } else {
        out.family = 2;
        if (!parse_ipv6_text(buf + tok_off[1], tok_len[1], &out.src_ip[0])) return PpError.BAD_ADDRESS;
        if (!parse_ipv6_text(buf + tok_off[2], tok_len[2], &out.dst_ip[0])) return PpError.BAD_ADDRESS;
    }

    uint sp = 0;
    uint dp = 0;
    if (!parse_uint_range(buf + tok_off[3], tok_len[3], 65535, &sp)) return PpError.BAD_PORT;
    if (!parse_uint_range(buf + tok_off[4], tok_len[4], 65535, &dp)) return PpError.BAD_PORT;
    out.src_port = (ushort)sp;
    out.dst_port = (ushort)dp;
    return PpError.OK;
}

fn PpError parse_ssl_subtlvs(char* buf, usz start, usz end, ProxyHeaderView* out) {
    if (start + 5 > end) return PpError.TRUNCATED_TLV;
    out.ssl.present = true;
    out.ssl.client_flags = buf[start];
    out.ssl.verify_res = read_u32_be(buf + start + 1);
    usz pos = start + 5;
    while (pos < end) {
        if (pos + 3 > end) return PpError.TRUNCATED_TLV;
        char sub_type = buf[pos];
        ushort sub_len = read_u16_be(buf + pos + 1);
        pos += 3;
        if (pos + (usz)sub_len > end) return PpError.TRUNCATED_TLV;
        if (sub_type == PP2_SUBTYPE_SSL_VERSION) {
            out.ssl.version_off = (ushort)pos;
            out.ssl.version_len = sub_len;
        } else if (sub_type == PP2_SUBTYPE_SSL_CN) {
            out.ssl.cn_off = (ushort)pos;
            out.ssl.cn_len = sub_len;
        } else if (sub_type == PP2_SUBTYPE_SSL_CIPHER) {
            out.ssl.cipher_off = (ushort)pos;
            out.ssl.cipher_len = sub_len;
        }
        pos += (usz)sub_len;
    }
    return PpError.OK;
}

fn PpError parse_v2(char* buf, usz len, ProxyHeaderView* out) {
    if (len < 16) return PpError.NEED_MORE;
    char ver_cmd = buf[12];
    if ((ver_cmd & 0xf0) != 0x20) return PpError.BAD_SIGNATURE;
    char cmd = ver_cmd & 0x0f;
    if (cmd != PP2_CMD_LOCAL && cmd != PP2_CMD_PROXY) return PpError.BAD_SIGNATURE;

    char fam_trans = buf[13];
    char fam = fam_trans & 0xf0;
    char trans = fam_trans & 0x0f;
    ushort payload_len = read_u16_be(buf + 14);
    usz total_len = 16 + (usz)payload_len;
    if (len < total_len) return PpError.NEED_MORE;

    out.version = 2;
    out.command = cmd;
    out.transport = trans;
    out.header_len = (ushort)total_len;

    usz addr_bytes = 0;
    if (fam == PP2_FAM_UNSPEC) {
        out.family = 0;
        addr_bytes = 0;
    } else if (fam == PP2_FAM_INET) {
        out.family = 1;
        addr_bytes = 12;
        if (payload_len < 12) return PpError.BAD_ADDRESS;
        for (usz i = 0; i < 4; i++) out.src_ip[i] = buf[16 + i];
        for (usz i = 0; i < 4; i++) out.dst_ip[i] = buf[20 + i];
        out.src_port = read_u16_be(buf + 24);
        out.dst_port = read_u16_be(buf + 26);
    } else if (fam == PP2_FAM_INET6) {
        out.family = 2;
        addr_bytes = 36;
        if (payload_len < 36) return PpError.BAD_ADDRESS;
        for (usz i = 0; i < 16; i++) out.src_ip[i] = buf[16 + i];
        for (usz i = 0; i < 16; i++) out.dst_ip[i] = buf[32 + i];
        out.src_port = read_u16_be(buf + 48);
        out.dst_port = read_u16_be(buf + 50);
    } else if (fam == PP2_FAM_UNIX) {
        out.family = 3;
        addr_bytes = 216;
        if (payload_len < 216) return PpError.BAD_ADDRESS;
        // Fold first 16 bytes of UNIX src/dst sun_path into src_ip/dst_ip view
        for (usz i = 0; i < 16; i++) out.src_ip[i] = buf[16 + i];
        for (usz i = 0; i < 16; i++) out.dst_ip[i] = buf[124 + i];
    } else {
        return PpError.BAD_ADDRESS;
    }

    usz pos = 16 + addr_bytes;
    while (pos < total_len) {
        if (pos + 3 > total_len) return PpError.TRUNCATED_TLV;
        char t = buf[pos];
        ushort tlen = read_u16_be(buf + pos + 1);
        pos += 3;
        if (pos + (usz)tlen > total_len) return PpError.TRUNCATED_TLV;
        if (out.tlv_count >= MAX_TLVS) return PpError.TOO_MANY_TLVS;

        ushort idx = out.tlv_count;
        out.tlvs[idx].type = t;
        out.tlvs[idx].offset = (ushort)pos;
        out.tlvs[idx].len = tlen;
        out.tlv_count++;

        if (t == PP2_TYPE_ALPN) {
            out.has_alpn = true;
            out.alpn_idx = idx;
        } else if (t == PP2_TYPE_AUTHORITY) {
            out.has_authority = true;
            out.authority_idx = idx;
        } else if (t == PP2_TYPE_UNIQUE_ID) {
            out.has_unique_id = true;
            out.unique_id_idx = idx;
        } else if (t == PP2_TYPE_CRC32C) {
            if (tlen != 4) return PpError.TRUNCATED_TLV;
            out.has_crc32c = true;
            uint expected = read_u32_be(buf + pos);
            uint computed = crc32c::crc32c_pp2(buf, total_len, pos, 4);
            if (computed != expected) {
                out.crc32c_valid = false;
                return PpError.BAD_CRC32C;
            }
            out.crc32c_valid = true;
        } else if (t == PP2_TYPE_SSL) {
            PpError serr = parse_ssl_subtlvs(buf, pos, pos + (usz)tlen, out);
            if (serr != PpError.OK) return serr;
        }

        pos += (usz)tlen;
    }

    return PpError.OK;
}

fn PpError decode_proxy_header(char* buf, usz len, ProxyHeaderView* out) {
    *out = {};

    if (is_v2_signature(buf, len)) {
        return parse_v2(buf, len, out);
    }
    return parse_v1(buf, len, out);
}
