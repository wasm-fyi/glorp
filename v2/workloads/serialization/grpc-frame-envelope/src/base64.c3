module base64;

alias Char16 = char[<16>];
alias Ulong2 = ulong[<2>];

const usz INVALID_LEN = 0xFFFFFFFF;
const char[64] B64_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn int b64_val(char c) @inline {
    if (c >= 'A' && c <= 'Z') return (int)(c - 'A');
    if (c >= 'a' && c <= 'z') return (int)(c - 'a') + 26;
    if (c >= '0' && c <= '9') return (int)(c - '0') + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

// Encodes `src[0..len]` into `dst`. If `padded` is false, omits '=' (gRPC -bin spec).
fn usz encode(char* src, usz len, char* dst, usz cap, bool padded) {
    usz out = 0;
    usz i = 0;
    while (i + 3 <= len) {
        if (out + 4 > cap) return 0;
        uint v = ((uint)src[i] << 16) | ((uint)src[i + 1] << 8) | (uint)src[i + 2];
        dst[out++] = B64_ALPHA[(v >> 18) & 0x3F];
        dst[out++] = B64_ALPHA[(v >> 12) & 0x3F];
        dst[out++] = B64_ALPHA[(v >> 6) & 0x3F];
        dst[out++] = B64_ALPHA[v & 0x3F];
        i += 3;
    }
    usz rem = len - i;
    if (rem == 1) {
        if (out + (padded ? 4 : 2) > cap) return 0;
        uint v = (uint)src[i] << 16;
        dst[out++] = B64_ALPHA[(v >> 18) & 0x3F];
        dst[out++] = B64_ALPHA[(v >> 12) & 0x3F];
        if (padded) {
            dst[out++] = '=';
            dst[out++] = '=';
        }
    } else if (rem == 2) {
        if (out + (padded ? 4 : 3) > cap) return 0;
        uint v = ((uint)src[i] << 16) | ((uint)src[i + 1] << 8);
        dst[out++] = B64_ALPHA[(v >> 18) & 0x3F];
        dst[out++] = B64_ALPHA[(v >> 12) & 0x3F];
        dst[out++] = B64_ALPHA[(v >> 6) & 0x3F];
        if (padded) {
            dst[out++] = '=';
        }
    }
    return out;
}

// Decodes padded or unpadded Base64 into `dst`; returns decoded length or INVALID_LEN on error.
fn usz decode(char* src, usz len, char* dst, usz cap) {
    while (len > 0 && src[len - 1] == '=') {
        len--;
    }
    if ((len & 3) == 1) return INVALID_LEN;

    usz out = 0;
    usz i = 0;
    while (i + 4 <= len) {
        int v0 = b64_val(src[i]);
        int v1 = b64_val(src[i + 1]);
        int v2 = b64_val(src[i + 2]);
        int v3 = b64_val(src[i + 3]);
        if ((v0 | v1 | v2 | v3) < 0) return INVALID_LEN;
        if (out + 3 > cap) return INVALID_LEN;
        uint v = ((uint)v0 << 18) | ((uint)v1 << 12) | ((uint)v2 << 6) | (uint)v3;
        dst[out++] = (char)((v >> 16) & 0xFF);
        dst[out++] = (char)((v >> 8) & 0xFF);
        dst[out++] = (char)(v & 0xFF);
        i += 4;
    }
    usz rem = len - i;
    if (rem == 2) {
        int v0 = b64_val(src[i]);
        int v1 = b64_val(src[i + 1]);
        if ((v0 | v1) < 0 || out + 1 > cap) return INVALID_LEN;
        uint v = ((uint)v0 << 18) | ((uint)v1 << 12);
        dst[out++] = (char)((v >> 16) & 0xFF);
    } else if (rem == 3) {
        int v0 = b64_val(src[i]);
        int v1 = b64_val(src[i + 1]);
        int v2 = b64_val(src[i + 2]);
        if ((v0 | v1 | v2) < 0 || out + 2 > cap) return INVALID_LEN;
        uint v = ((uint)v0 << 18) | ((uint)v1 << 12) | ((uint)v2 << 6);
        dst[out++] = (char)((v >> 16) & 0xFF);
        dst[out++] = (char)((v >> 8) & 0xFF);
    }
    return out;
}

// SIMD128 16-byte parallel XOR + byte-sum digest for frame payload integrity verification.
fn ulong simd_checksum(char* data, usz len) @noinline {
    Ulong2 acc = { 0x243F6A8885A308D3, 0x13198A2E03707344 };
    Ulong2 mul = { 0x9E3779B97F4A7C15, 0xBF58476D1CE4E5B9 };
    usz i = 0;
    for (; i + 16 <= len; i += 16) {
        Ulong2 v = *(Ulong2*)(data + i);
        acc = (acc ^ v) * mul;
        acc = acc ^ (acc >> 29);
    }
    ulong h = acc[0] ^ acc[1];
    for (; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}

// SIMD128 check if slice contains only printable non-percent ASCII [0x20..0x7E] \ {'%'}.
fn bool simd_is_clean_ascii(char* data, usz len) @noinline {
    Char16 msb = { 0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80 };
    Char16 bias = { 0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60,0x60 };
    Char16 del = { 0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F,0x7F };
    Char16 pct = { '%','%','%','%','%','%','%','%','%','%','%','%','%','%','%','%' };
    Char16 zero = { 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0 };
    Ulong2 ones64 = { 0x0101010101010101, 0x0101010101010101 };
    Ulong2 msb64 = { 0x8080808080808080, 0x8080808080808080 };
    usz i = 0;
    for (; i + 16 <= len; i += 16) {
        Char16 c = *(Char16*)(data + i);
        // All 16 bytes must be < 0x80 and >= 0x20
        if ((c & msb) != zero) return false;
        if (((c + bias) & msb) != msb) return false;
        // Detect any 0x7F or '%' byte across all 16 lanes via Ulong2 SWAR zero-byte test
        Char16 x_del = c ^ del;
        Char16 x_pct = c ^ pct;
        Ulong2 v_del = *(Ulong2*)&x_del;
        Ulong2 v_pct = *(Ulong2*)&x_pct;
        Ulong2 z_del = (v_del - ones64) & (~v_del) & msb64;
        Ulong2 z_pct = (v_pct - ones64) & (~v_pct) & msb64;
        if ((z_del[0] | z_del[1] | z_pct[0] | z_pct[1]) != 0) return false;
    }
    for (; i < len; i++) {
        char ch = data[i];
        if (ch < 0x20 || ch >= 0x7F || ch == '%') return false;
    }
    return true;
}
