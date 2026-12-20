module jwt;

alias Char16 = char[<16>];
alias Ulong2 = ulong[<2>];

const uint JWT_OK           = 0;
const uint ERR_FEW_DOTS     = 1;
const uint ERR_MANY_DOTS    = 2;
const uint ERR_EMPTY_HDR    = 3;
const uint ERR_EMPTY_PAY    = 4;
const uint ERR_BAD_B64URL   = 5;
const uint ERR_BAD_MOD4     = 6;
const uint ERR_BAD_HDR_JSON = 7;

struct JwtSpan {
    uint off;
    uint len;
}

struct JwtResult {
    uint status;
    JwtSpan header;
    JwtSpan payload;
    JwtSpan signature;
    uint alg_tag;
    uint simd_chunks;
}

// Signed lookup table (-1 invalid, 0..63 Base64URL sextet) exercising Wasm sign-extension.
const ichar[256] B64URL_REV = {
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,
    52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-1,-1,-1,
    -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
    15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,63,
    -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
    41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
};

fn bool is_b64url_byte(char c) @inline {
    int v = (int)B64URL_REV[(usz)c];
    return v >= 0;
}

fn uint decode_b64url(char* src, uint len, char* dst, uint dst_cap) {
    if ((len & 3) == 1) return 0;
    uint out = 0;
    uint i = 0;
    while (i + 4 <= len) {
        int a = (int)B64URL_REV[(usz)src[i]];
        int b = (int)B64URL_REV[(usz)src[i + 1]];
        int c = (int)B64URL_REV[(usz)src[i + 2]];
        int d = (int)B64URL_REV[(usz)src[i + 3]];
        if ((a | b | c | d) < 0) return 0;
        uint triple = ((uint)a << 18) | ((uint)b << 12) | ((uint)c << 6) | (uint)d;
        if (out + 3 > dst_cap) return out;
        dst[out++] = (char)((triple >> 16) & 0xFF);
        dst[out++] = (char)((triple >> 8) & 0xFF);
        dst[out++] = (char)(triple & 0xFF);
        i += 4;
    }
    uint rem = len - i;
    if (rem == 2) {
        int a = (int)B64URL_REV[(usz)src[i]];
        int b = (int)B64URL_REV[(usz)src[i + 1]];
        if ((a | b) < 0) return 0;
        if (out < dst_cap) dst[out++] = (char)(((uint)a << 2) | ((uint)b >> 4));
    } else if (rem == 3) {
        int a = (int)B64URL_REV[(usz)src[i]];
        int b = (int)B64URL_REV[(usz)src[i + 1]];
        int c = (int)B64URL_REV[(usz)src[i + 2]];
        if ((a | b | c) < 0) return 0;
        uint pair = ((uint)a << 10) | ((uint)b << 4) | ((uint)c >> 2);
        if (out + 2 <= dst_cap) {
            dst[out++] = (char)((pair >> 8) & 0xFF);
            dst[out++] = (char)(pair & 0xFF);
        }
    }
    return out;
}

fn uint extract_alg_tag(char* json, uint len) {
    if (len < 2 || json[0] != '{' || json[len - 1] != '}') return 0;
    uint tag = 0;
    for (uint i = 0; i + 6 < len; i++) {
        if (json[i] == '"' && json[i + 1] == 'a' && json[i + 2] == 'l' &&
            json[i + 3] == 'g' && json[i + 4] == '"') {
            uint j = i + 5;
            while (j < len && (json[j] == ' ' || json[j] == ':')) j++;
            if (j < len && json[j] == '"') {
                j++;
                uint h = 2166136261;
                while (j < len && json[j] != '"') {
                    h ^= (uint)json[j];
                    h *= 16777619;
                    j++;
                }
                tag = h | 1;
            }
            break;
        }
    }
    return tag;
}

// SIMD128 16-byte chunk dot-scanner and Base64URL range validator.
fn JwtResult parse_jwt(char* buf, uint len) {
    JwtResult res;
    res.status = JWT_OK;
    res.alg_tag = 0;
    res.simd_chunks = 0;

    uint[2] dots;
    uint dot_cnt = 0;
    uint i = 0;

    Char16 v_dot  = { '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.' };
    Char16 v_dash = { '-','-','-','-','-','-','-','-','-','-','-','-','-','-','-','-' };
    Char16 v_und  = { '_','_','_','_','_','_','_','_','_','_','_','_','_','_','_','_' };
    Char16 v_80   = { 0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80,0x80 };
    Char16 v_a    = { 'a','a','a','a','a','a','a','a','a','a','a','a','a','a','a','a' };
    Char16 v_capA = { 'A','A','A','A','A','A','A','A','A','A','A','A','A','A','A','A' };
    Char16 v_0    = { '0','0','0','0','0','0','0','0','0','0','0','0','0','0','0','0' };
    Char16 v_26   = { 26,26,26,26,26,26,26,26,26,26,26,26,26,26,26,26 };
    Char16 v_10   = { 10,10,10,10,10,10,10,10,10,10,10,10,10,10,10,10 };
    Char16 v_01   = { 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1 };

    while (i + 16 <= len) {
        Char16 ch = *(Char16*)(buf + i);
        // SIMD128 dot detection and unsigned range checks: (ch - lo) < width <=> ((ch - lo) - width) has MSB set (unsigned underflow)
        Char16 is_dot  = (Char16)(ch == v_dot);
        Char16 is_dash = (Char16)(ch == v_dash);
        Char16 is_und  = (Char16)(ch == v_und);
        Char16 is_lo   = ((ch - v_a) - v_26) & v_80;
        Char16 is_hi   = ((ch - v_capA) - v_26) & v_80;
        Char16 is_dig  = ((ch - v_0) - v_10) & v_80;
        // Wait: when (ch - lo) >= 0x80 (e.g. ch < lo or non-ASCII), (ch - lo) - 26 could still have bit 7 set unless we also mask ~(ch - lo) & v_80!
        Char16 lo_ok   = is_lo & (~(ch - v_a) & v_80);
        Char16 hi_ok   = is_hi & (~(ch - v_capA) & v_80);
        Char16 dig_ok  = is_dig & (~(ch - v_0) & v_80);
        Char16 ok_b64  = ((lo_ok | hi_ok | dig_ok) >> 7) | ((is_dash | is_und) & v_01);
        Char16 ok_all  = ok_b64 | (is_dot & v_01);

        res.simd_chunks++;

        Ulong2* u_ok = (Ulong2*)&ok_all;
        if ((*u_ok)[0] != 0x0101010101010101 || (*u_ok)[1] != 0x0101010101010101) {
            res.status = ERR_BAD_B64URL;
            return res;
        }
        Ulong2* u_dot = (Ulong2*)&is_dot;
        if (((*u_dot)[0] | (*u_dot)[1]) != 0) {
            for (uint lane = 0; lane < 16; lane++) {
                if (buf[i + lane] == '.') {
                    if (dot_cnt < 2) {
                        dots[dot_cnt++] = i + lane;
                    } else {
                        res.status = ERR_MANY_DOTS;
                        return res;
                    }
                }
            }
        }
        i += 16;
    }

    while (i < len) {
        char c = buf[i];
        if (c == '.') {
            if (dot_cnt < 2) {
                dots[dot_cnt++] = i;
            } else {
                res.status = ERR_MANY_DOTS;
                return res;
            }
        } else if (!is_b64url_byte(c)) {
            res.status = ERR_BAD_B64URL;
            return res;
        }
        i++;
    }

    if (dot_cnt < 2) {
        res.status = ERR_FEW_DOTS;
        return res;
    }

    uint d0 = dots[0];
    uint d1 = dots[1];
    res.header = { 0, d0 };
    res.payload = { d0 + 1, d1 - d0 - 1 };
    res.signature = { d1 + 1, len - d1 - 1 };

    if (res.header.len == 0) {
        res.status = ERR_EMPTY_HDR;
        return res;
    }
    if (res.payload.len == 0) {
        res.status = ERR_EMPTY_PAY;
        return res;
    }
    if ((res.header.len & 3) == 1 || (res.payload.len & 3) == 1 || (res.signature.len & 3) == 1) {
        res.status = ERR_BAD_MOD4;
        return res;
    }

    char[256] hdr_json;
    uint hlen = res.header.len;
    if (hlen > 340) hlen = 340;
    uint decoded_len = decode_b64url(buf, hlen, &hdr_json[0], 256);
    if (decoded_len == 0) {
        res.status = ERR_BAD_HDR_JSON;
        return res;
    }
    res.alg_tag = extract_alg_tag(&hdr_json[0], decoded_len);
    if (res.alg_tag == 0) {
        res.status = ERR_BAD_HDR_JSON;
        return res;
    }
    return res;
}
