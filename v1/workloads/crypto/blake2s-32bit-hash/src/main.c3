module main;
import blake2s;

fn uint fnv1a32_mix(uint h, char* data, usz len) {
    for (usz i = 0; i < len; i++) {
        h ^= (uint)data[i];
        h *= 0x01000193;
    }
    return h;
}

fn bool eq_bytes(char* a, char* b, usz n) {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn bool verify_rfc_vectors() {
    char[3] abc = { 'a', 'b', 'c' };
    char[32] out;

    // RFC 7693 Appendix B: BLAKE2s-256("abc")
    char[32] exp_abc = {
        0x50, 0x8c, 0x5e, 0x8c, 0x32, 0x7c, 0x14, 0xe2,
        0xe1, 0xa7, 0x2b, 0xa3, 0x4e, 0xeb, 0x45, 0x2f,
        0x37, 0x45, 0x8b, 0x20, 0x9e, 0xd6, 0x3a, 0x29,
        0x4d, 0x99, 0x9b, 0x4c, 0x86, 0x67, 0x59, 0x82
    };
    Blake2sState st;
    blake2s::init(&st, 32, null, 0, null, null);
    blake2s::update(&st, &abc[0], 3);
    blake2s::final(&st, &out[0]);
    if (!eq_bytes(&out[0], &exp_abc[0], 32)) return false;

    // Keyed BLAKE2s-256("abc", key = 0x00..0x1f)
    char[32] key;
    for (usz i = 0; i < 32; i++) key[i] = (char)i;
    char[32] exp_keyed = {
        0xa2, 0x81, 0xf7, 0x25, 0x75, 0x49, 0x69, 0xa7,
        0x02, 0xf6, 0xfe, 0x36, 0xfc, 0x59, 0x1b, 0x7d,
        0xef, 0x86, 0x6e, 0x4b, 0x70, 0x17, 0x3e, 0xce,
        0x40, 0x2f, 0xc0, 0x1c, 0x06, 0x4d, 0x6b, 0x65
    };
    blake2s::init(&st, 32, &key[0], 32, null, null);
    blake2s::update(&st, &abc[0], 1);
    blake2s::update(&st, &abc[1], 2);
    blake2s::final(&st, &out[0]);
    if (!eq_bytes(&out[0], &exp_keyed[0], 32)) return false;

    return true;
}

fn uint benchmark() @export("benchmark") {
    if (!verify_rfc_vectors()) return 0;

    uint checksum = 0x811c9dc5;
    char[512] msg;
    char[32] key;
    char[8] salt;
    char[8] personal;
    char[32] digest;
    char[4] outlens = { 16, 20, 28, 32 };

    for (usz round = 0; round < 128; round++) {
        usz msg_len = (round * 41 + 13) % 512;
        for (usz i = 0; i < msg_len; i++) {
            msg[i] = (char)((i * 97 + round * 31 + 5) & 0xff);
        }
        char key_len = (round & 1) != 0 ? (char)32 : (char)0;
        for (usz i = 0; i < 32; i++) key[i] = (char)((round * 17 + i * 7) & 0xff);
        for (usz i = 0; i < 8; i++) {
            salt[i] = (char)((round + i * 19) & 0xff);
            personal[i] = (char)((round * 3 + i * 29) & 0xff);
        }

        char outlen = outlens[round & 3];
        Blake2sState st;
        blake2s::init(
            &st,
            outlen,
            key_len != 0 ? &key[0] : null,
            key_len,
            (round & 2) != 0 ? &salt[0] : null,
            (round & 4) != 0 ? &personal[0] : null
        );

        // Stream in irregular chunks to exercise buffer accumulation and block boundary paths
        usz off = 0;
        usz step = 7 + (round % 53);
        while (off < msg_len) {
            usz take = msg_len - off;
            if (take > step) take = step;
            blake2s::update(&st, &msg[off], take);
            off += take;
            step = (step * 3 + 5) % 61 + 1;
        }
        blake2s::final(&st, &digest[0]);
        checksum = fnv1a32_mix(checksum, &digest[0], (usz)outlen);
    }

    return checksum;
}
