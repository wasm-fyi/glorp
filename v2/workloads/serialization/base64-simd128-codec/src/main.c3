module main;
import base64;

const usz MAX_RAW = 8192;
const usz MAX_ENC = 12288;

char[MAX_RAW + 64] raw_buf;
char[MAX_ENC + 64] enc_simd;
char[MAX_ENC + 64] enc_scalar;
char[MAX_RAW + 64] dec_simd;
char[MAX_RAW + 64] dec_scalar;
char[64] probe_buf;
char[64] probe_out;

fn uint fnv1a_u32(uint h, uint v) {
    uint x = h;
    x = (x ^ (v & 0xFF)) * 16777619;
    x = (x ^ ((v >> 8) & 0xFF)) * 16777619;
    x = (x ^ ((v >> 16) & 0xFF)) * 16777619;
    x = (x ^ ((v >> 24) & 0xFF)) * 16777619;
    return x;
}

fn uint fnv1a_bytes(uint h, char* p, usz n) {
    uint x = h;
    for (usz i = 0; i < n; i++) {
        x = (x ^ (uint)p[i]) * 16777619;
    }
    return x;
}

fn void gen_payload(char* out, usz n, uint seed) {
    uint rng = seed;
    for (usz i = 0; i < n; i++) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        out[i] = (char)((rng >> 8) & 0xFF);
    }
}

fn uint benchmark() @export("benchmark") {
    uint hash = 2166136261;
    usz[6] lengths = { 37, 192, 513, 1537, 4094, 8191 };
    uint[6] seeds = { 0x11223344, 0xCAFEBABE, 0xDEADBEEF, 0x13579BDF, 0x2468ACE0, 0x9E3779B9 };

    base64::EncodeFn simd_enc = base64::codec_dispatch[0].encode;
    base64::DecodeFn simd_dec = base64::codec_dispatch[0].decode;
    base64::EncodeFn ref_enc  = base64::codec_dispatch[1].encode;
    base64::DecodeFn ref_dec  = base64::codec_dispatch[1].decode;

    for (usz c = 0; c < 6; c++) {
        usz n = lengths[c];
        gen_payload(&raw_buf[0], n, seeds[c]);

        for (int is_url = 0; is_url <= 1; is_url++) {
            usz len_s = simd_enc(&raw_buf[0], n, &enc_simd[0], is_url);
            usz len_r = ref_enc(&raw_buf[0], n, &enc_scalar[0], is_url);
            if (len_s != len_r) return 0xDEAD0001;

            for (usz i = 0; i < len_s; i++) {
                if (enc_simd[i] != enc_scalar[i]) return 0xDEAD0002;
            }

            usz dec_s = simd_dec(&enc_simd[0], len_s, &dec_simd[0], is_url);
            usz dec_r = ref_dec(&enc_simd[0], len_s, &dec_scalar[0], is_url);
            if (dec_s != n || dec_r != n) return 0xDEAD0003;

            for (usz i = 0; i < n; i++) {
                if (dec_simd[i] != raw_buf[i] || dec_scalar[i] != raw_buf[i]) return 0xDEAD0004;
            }

            hash = fnv1a_u32(hash, (uint)len_s);
            hash = fnv1a_bytes(hash, &enc_simd[0], len_s);
        }
    }

    /* Exhaustive 256-byte range verifier check via SIMD 16-byte blocks */
    for (int is_url = 0; is_url <= 1; is_url++) {
        for (usz b = 0; b < 256; b++) {
            for (usz k = 0; k < 16; k++) {
                probe_buf[k] = 'A';
            }
            probe_buf[b & 15] = (char)b;
            usz r_simd = simd_dec(&probe_buf[0], 16, &probe_out[0], is_url);
            usz r_ref  = ref_dec(&probe_buf[0], 16, &probe_out[0], is_url);
            int valid_simd = (r_simd == 12) ? 1 : 0;
            int valid_ref  = (r_ref == 12) ? 1 : 0;
            if (valid_simd != valid_ref) return 0xDEAD0005;
            hash = fnv1a_u32(hash, (uint)valid_simd);
        }
    }

    return hash;
}
