module base64;
import tables;

extern fn usz simd_b64_encode(char* src, usz len, char* dst, int is_url);
extern fn usz simd_b64_decode(char* src, usz len, char* dst, int is_url);

alias EncodeFn = fn usz(char*, usz, char*, int);
alias DecodeFn = fn usz(char*, usz, char*, int);

struct CodecOps {
    EncodeFn encode;
    DecodeFn decode;
}

fn usz scalar_encode(char* src, usz len, char* dst, int is_url) {
    char* alpha = (is_url != 0) ? &tables::URL_ALPHA[0] : &tables::STD_ALPHA[0];
    usz i = 0;
    usz o = 0;
    while (i + 3 <= len) {
        uint v = ((uint)src[i] << 16) | ((uint)src[i + 1] << 8) | (uint)src[i + 2];
        dst[o]     = alpha[(v >> 18) & 63];
        dst[o + 1] = alpha[(v >> 12) & 63];
        dst[o + 2] = alpha[(v >> 6) & 63];
        dst[o + 3] = alpha[v & 63];
        i += 3;
        o += 4;
    }
    usz rem = len - i;
    if (rem == 1) {
        uint v = (uint)src[i];
        dst[o++] = alpha[(v >> 2) & 63];
        dst[o++] = alpha[(v & 3) << 4];
        if (is_url == 0) {
            dst[o++] = '=';
            dst[o++] = '=';
        }
    } else if (rem == 2) {
        uint v = ((uint)src[i] << 8) | (uint)src[i + 1];
        dst[o++] = alpha[(v >> 10) & 63];
        dst[o++] = alpha[(v >> 4) & 63];
        dst[o++] = alpha[(v & 15) << 2];
        if (is_url == 0) {
            dst[o++] = '=';
        }
    }
    return o;
}

fn usz scalar_decode(char* src, usz len, char* dst, int is_url) {
    usz pad = 0;
    if (is_url == 0) {
        if ((len & 3) != 0) return (usz)-1;
        if (len >= 2 && src[len - 1] == '=') {
            pad = 1;
            if (src[len - 2] == '=') pad = 2;
        }
    } else {
        if ((len & 3) == 1) return (usz)-1;
    }

    usz body_len = len - (pad > 0 ? 4 : 0);
    usz i = 0;
    usz o = 0;
    while (i + 4 <= body_len) {
        int a = tables::decode_char_scalar(src[i], is_url);
        int b = tables::decode_char_scalar(src[i + 1], is_url);
        int c = tables::decode_char_scalar(src[i + 2], is_url);
        int d = tables::decode_char_scalar(src[i + 3], is_url);
        if (a < 0 || b < 0 || c < 0 || d < 0) return (usz)-1;
        uint acc = ((uint)a << 18) | ((uint)b << 12) | ((uint)c << 6) | (uint)d;
        dst[o++] = (char)((acc >> 16) & 0xFF);
        dst[o++] = (char)((acc >> 8) & 0xFF);
        dst[o++] = (char)(acc & 0xFF);
        i += 4;
    }
    usz rem = len - i;
    if (rem > 0) {
        if (rem == 1) return (usz)-1;
        usz data_chars = rem - pad;
        int[4] vals = { 0, 0, 0, 0 };
        for (usz k = 0; k < data_chars; k++) {
            int v = tables::decode_char_scalar(src[i + k], is_url);
            if (v < 0) return (usz)-1;
            vals[k] = v;
        }
        if (data_chars == 2) {
            if ((vals[1] & 0x0F) != 0) return (usz)-1;
            dst[o++] = (char)((vals[0] << 2) | (vals[1] >> 4));
        } else if (data_chars == 3) {
            if ((vals[2] & 0x03) != 0) return (usz)-1;
            dst[o++] = (char)((vals[0] << 2) | (vals[1] >> 4));
            dst[o++] = (char)(((vals[1] & 0x0F) << 4) | (vals[2] >> 2));
        } else {
            return (usz)-1;
        }
    }
    return o;
}

CodecOps[2] codec_dispatch = {
    { &simd_b64_encode, &simd_b64_decode },
    { &scalar_encode, &scalar_decode }
};
