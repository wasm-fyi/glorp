module main;
import vbyte;

const usz NUM_VALS = 16384;
const usz BUF_CAP = NUM_VALS * 5 + 64;

uint[NUM_VALS] input_vals;
char[BUF_CAP] encoded_buf;
uint[NUM_VALS + 16] simd_decoded;
uint[NUM_VALS + 16] scalar_decoded;

alias DatasetGenFn = fn void(uint*, usz);

fn uint fnv1a_u32(uint h, uint v) {
    uint x = h;
    x = (x ^ (v & 0xFF)) * 16777619;
    x = (x ^ ((v >> 8) & 0xFF)) * 16777619;
    x = (x ^ ((v >> 16) & 0xFF)) * 16777619;
    x = (x ^ ((v >> 24) & 0xFF)) * 16777619;
    return x;
}

// Inverted-index posting-list gaps (skewed 1..3 byte varints)
fn void gen_posting_deltas(uint* out, usz n) {
    uint rng = 0x13579BDF;
    for (usz i = 0; i < n; i++) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        uint bucket = rng & 15;
        if (bucket < 9) {
            out[i] = (rng >> 8) & 0x7F; // 1-byte
        } else if (bucket < 13) {
            out[i] = 128 + ((rng >> 8) & 0x3FFF); // 2-byte
        } else if (bucket < 15) {
            out[i] = 16384 + ((rng >> 8) & 0x1FFFFF); // 3-byte
        } else {
            out[i] = (rng >> 2) | 0x10000000; // 5-byte stress case
        }
    }
}

// Mixed 1..5 byte telemetry + 28-bit/32-bit timestamps
fn void gen_mixed_varints(uint* out, usz n) {
    uint rng = 0xCAFEBABE;
    for (usz i = 0; i < n; i++) {
        rng = rng * 1664525 + 1013904223;
        uint sel = (uint)(i & 7);
        if (sel < 3) {
            out[i] = rng & 0x7F;
        } else if (sel < 5) {
            out[i] = rng & 0x3FFF;
        } else if (sel == 5) {
            out[i] = rng & 0x1FFFFF;
        } else if (sel == 6) {
            out[i] = rng & 0x0FFFFFFF; // 4-byte
        } else {
            out[i] = rng; // up to 5-byte
        }
    }
}

DatasetGenFn[2] dataset_generators = { &gen_posting_deltas, &gen_mixed_varints };

fn uint benchmark() @export("benchmark") {
    uint hash = 2166136261;

    for (usz d = 0; d < 2; d++) {
        DatasetGenFn gen = dataset_generators[d];
        gen(&input_vals[0], NUM_VALS);

        usz enc_len = vbyte::encode_leb128(&input_vals[0], NUM_VALS, &encoded_buf[0]);
        for (usz p = 0; p < 32; p++) {
            encoded_buf[enc_len + p] = 0;
        }

        usz n_simd = vbyte::decode_masked_vbyte(&encoded_buf[0], enc_len, &simd_decoded[0]);
        usz n_scalar = vbyte::decode_scalar_leb128(&encoded_buf[0], enc_len, &scalar_decoded[0]);

        if (n_simd != NUM_VALS || n_scalar != NUM_VALS) {
            return 0xDEAD0001;
        }

        for (usz i = 0; i < NUM_VALS; i++) {
            if (simd_decoded[i] != input_vals[i] || scalar_decoded[i] != input_vals[i]) {
                return 0xDEAD0002;
            }
        }

        hash = fnv1a_u32(hash, (uint)enc_len);
        for (usz i = 0; i < NUM_VALS; i++) {
            hash = fnv1a_u32(hash, simd_decoded[i]);
        }
    }
    return hash;
}
