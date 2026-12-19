module grpc;

import base64;

const ulong INVALID_U64 = 0xFFFFFFFFFFFFFFFF;
const char[16] HEX_UPPER = "0123456789ABCDEF";

struct GrpcFrame {
    char compressed;
    uint length;
    char* payload;
}

struct MetadataEntry {
    char[64] key;
    usz key_len;
    char[256] val;
    usz val_len;
    bool is_bin;
}

fn int hex_digit(char c) @inline {
    if (c >= '0' && c <= '9') return (int)(c - '0');
    if (c >= 'A' && c <= 'F') return (int)(c - 'A') + 10;
    if (c >= 'a' && c <= 'f') return (int)(c - 'a') + 10;
    return -1;
}

// gRPC HTTP/2 percent-encoding for grpc-message: encodes bytes < 0x20, >= 0x7F, or '%'.
fn usz percent_encode(char* src, usz len, char* dst, usz cap) {
    if (base64::simd_is_clean_ascii(src, len) && len <= cap) {
        for (usz i = 0; i < len; i++) dst[i] = src[i];
        return len;
    }
    usz out = 0;
    for (usz i = 0; i < len; i++) {
        char ch = src[i];
        if (ch < 0x20 || ch >= 0x7F || ch == '%') {
            if (out + 3 > cap) return 0;
            dst[out++] = '%';
            dst[out++] = HEX_UPPER[(ch >> 4) & 0xF];
            dst[out++] = HEX_UPPER[ch & 0xF];
        } else {
            if (out + 1 > cap) return 0;
            dst[out++] = ch;
        }
    }
    return out;
}

fn usz percent_decode(char* src, usz len, char* dst, usz cap) {
    usz out = 0;
    usz i = 0;
    while (i < len) {
        if (out + 1 > cap) return base64::INVALID_LEN;
        if (src[i] == '%' && i + 2 < len) {
            int hi = hex_digit(src[i + 1]);
            int lo = hex_digit(src[i + 2]);
            if (hi >= 0 && lo >= 0) {
                dst[out++] = (char)((hi << 4) | lo);
                i += 3;
                continue;
            }
        }
        dst[out++] = src[i++];
    }
    return out;
}

// Parses gRPC Timeout header ("100m", "5S", "250000u", "1H") into nanoseconds.
// Returns ulong.max on invalid syntax or >8 digits.
fn ulong parse_timeout_ns(char* s, usz len) {
    if (len < 2 || len > 9) return INVALID_U64;
    char unit = s[len - 1];
    ulong val = 0;
    for (usz i = 0; i < len - 1; i++) {
        char ch = s[i];
        if (ch < '0' || ch > '9') return INVALID_U64;
        val = val * 10 + (ulong)(ch - '0');
    }
    switch (unit) {
        case 'n': return val;
        case 'u': return val * 1_000;
        case 'm': return val * 1_000_000;
        case 'S': return val * 1_000_000_000;
        case 'M': return val * 60_000_000_000;
        case 'H': return val * 3_600_000_000_000;
        default: return INVALID_U64;
    }
}

// Normalizes nanoseconds into canonical shortest gRPC timeout representation (<= 8 digits).
fn usz format_timeout_canonical(ulong ns, char* dst, usz cap) {
    const ulong[6] DIVS = {
        3_600_000_000_000,
        60_000_000_000,
        1_000_000_000,
        1_000_000,
        1_000,
        1
    };
    const char[6] UNITS = { 'H', 'M', 'S', 'm', 'u', 'n' };

    ulong chosen_val = ns;
    char chosen_unit = 'n';
    for (int u = 0; u < 6; u++) {
        if (ns >= DIVS[u] && (ns % DIVS[u]) == 0) {
            ulong q = ns / DIVS[u];
            if (q <= 99_999_999) {
                chosen_val = q;
                chosen_unit = UNITS[u];
                break;
            }
        }
    }
    if (chosen_val > 99_999_999) {
        for (int u = 5; u >= 0; u--) {
            ulong q = ns / DIVS[u];
            if (q <= 99_999_999) {
                chosen_val = q;
                chosen_unit = UNITS[u];
                break;
            }
        }
    }

    char[16] tmp;
    usz n = 0;
    if (chosen_val == 0) {
        tmp[n++] = '0';
    } else {
        ulong x = chosen_val;
        while (x > 0) {
            tmp[n++] = (char)('0' + (x % 10));
            x /= 10;
        }
    }
    if (n + 1 > cap) return 0;
    usz out = 0;
    while (n > 0) {
        dst[out++] = tmp[--n];
    }
    dst[out++] = chosen_unit;
    return out;
}

// Simple deterministic run-length packet compressor for gRPC Compressed-Flag = 1 envelopes.
// Format: [0x80|count (run of 3..130 identical bytes)] or [count-1 (literal 1..128 bytes)]
fn usz compress_rle(char* src, usz len, char* dst, usz cap) {
    usz i = 0;
    usz out = 0;
    while (i < len) {
        usz run = 1;
        while (i + run < len && run < 130 && src[i + run] == src[i]) {
            run++;
        }
        if (run >= 3) {
            if (out + 2 > cap) return base64::INVALID_LEN;
            dst[out++] = (char)(0x80 | (run - 3));
            dst[out++] = src[i];
            i += run;
        } else {
            usz lit_start = i;
            usz lit = 0;
            while (i < len && lit < 128) {
                usz r2 = 1;
                while (i + r2 < len && r2 < 3 && src[i + r2] == src[i]) r2++;
                if (r2 >= 3) break;
                i++;
                lit++;
            }
            if (out + 1 + lit > cap) return base64::INVALID_LEN;
            dst[out++] = (char)(lit - 1);
            for (usz k = 0; k < lit; k++) {
                dst[out++] = src[lit_start + k];
            }
        }
    }
    return out;
}

fn usz decompress_rle(char* src, usz len, char* dst, usz cap) {
    usz i = 0;
    usz out = 0;
    while (i < len) {
        char tag = src[i++];
        if ((tag & 0x80) != 0) {
            usz run = (usz)(tag & 0x7F) + 3;
            if (i >= len || out + run > cap) return base64::INVALID_LEN;
            char b = src[i++];
            for (usz k = 0; k < run; k++) dst[out++] = b;
        } else {
            usz lit = (usz)tag + 1;
            if (i + lit > len || out + lit > cap) return base64::INVALID_LEN;
            for (usz k = 0; k < lit; k++) dst[out++] = src[i++];
        }
    }
    return out;
}

// Writes 5-byte gRPC LPM envelope (1-byte compressed flag + 4-byte BE length + payload).
fn usz encode_frame(char* payload, usz len, bool compress, char* dst, usz cap, char* scratch, usz scratch_cap) {
    char* body = payload;
    usz body_len = len;
    char flag = 0;
    if (compress) {
        usz clen = compress_rle(payload, len, scratch, scratch_cap);
        if (clen != base64::INVALID_LEN && clen < len) {
            body = scratch;
            body_len = clen;
            flag = 1;
        }
    }
    if (5 + body_len > cap) return 0;
    dst[0] = flag;
    dst[1] = (char)((body_len >> 24) & 0xFF);
    dst[2] = (char)((body_len >> 16) & 0xFF);
    dst[3] = (char)((body_len >> 8) & 0xFF);
    dst[4] = (char)(body_len & 0xFF);
    for (usz i = 0; i < body_len; i++) {
        dst[5 + i] = body[i];
    }
    return 5 + body_len;
}

// Parses one 5-byte header + payload from `stream[off..total]`, decompressing if flag==1.
fn bool decode_next_frame(
    char* stream,
    usz total,
    usz* off,
    char* out_payload,
    usz out_cap,
    usz* out_len,
    char* out_flag
) {
    if (*off + 5 > total) return false;
    char flag = stream[*off];
    uint msg_len = ((uint)stream[*off + 1] << 24) |
                   ((uint)stream[*off + 2] << 16) |
                   ((uint)stream[*off + 3] << 8) |
                   (uint)stream[*off + 4];
    if (*off + 5 + (usz)msg_len > total) return false;

    char* body = stream + *off + 5;
    if (flag == 0) {
        if ((usz)msg_len > out_cap) return false;
        for (usz i = 0; i < (usz)msg_len; i++) out_payload[i] = body[i];
        *out_len = (usz)msg_len;
    } else if (flag == 1) {
        usz dlen = decompress_rle(body, (usz)msg_len, out_payload, out_cap);
        if (dlen == base64::INVALID_LEN) return false;
        *out_len = dlen;
    } else {
        return false;
    }
    *out_flag = flag;
    *off += 5 + (usz)msg_len;
    return true;
}
