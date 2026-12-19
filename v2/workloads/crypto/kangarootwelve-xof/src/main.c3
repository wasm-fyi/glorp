module main;

import k12;

const usz MAX_MSG = 90000;
const usz MAX_OUT = 1024;

char[MAX_MSG] g_msg;
char[64] g_custom;
char[MAX_OUT] g_out;
k12::K12Tree g_tree;

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) d[i] = c;
    return dst;
}

fn ulong fnv1a_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a_bytes(ulong h, char* p, usz n) {
    for (usz i = 0; i < n; i++) {
        h ^= (ulong)p[i];
        h *= 1099511628211;
    }
    return h;
}

fn bool check_hex32(char* actual, char[32] expected) {
    for (usz i = 0; i < 32; i++) {
        if (actual[i] != expected[i]) return false;
    }
    return true;
}

fn uint verify_kat() {
    // 1. Official IETF KangarooTwelve KAT: M = "", C = "", L = 32
    // Expected: 1ac2d450fc3b4205d19da7bfca1b37513c0803577ac7167f06fe2ce1f0ef39e5
    char[32] kat_empty = {
        0x1a, 0xc2, 0xd4, 0x50, 0xfc, 0x3b, 0x42, 0x05,
        0xd1, 0x9d, 0xa7, 0xbf, 0xca, 0x1b, 0x37, 0x51,
        0x3c, 0x08, 0x03, 0x57, 0x7a, 0xc7, 0x16, 0x7f,
        0x06, 0xfe, 0x2c, 0xe1, 0xf0, 0xef, 0x39, 0xe5,
    };
    k12::k12_hash(&g_msg[0], 0, &g_custom[0], 0, &g_out[0], 32, &g_tree);
    if (!check_hex32(&g_out[0], kat_empty)) return 0xDEAD0001;

    // 2. Multi-chunk KangarooTwelve tree hash KAT:
    // M = [i % 251 for i in 0..83521], C = "K12", L = 32
    // Expected: 75c766c16f50c549b9c1b540b63b3cc73e23256139d7344b5a535a71d16a37f0
    for (usz i = 0; i < 83521; i++) {
        g_msg[i] = (char)(i % 251);
    }
    g_custom[0] = 'K';
    g_custom[1] = '1';
    g_custom[2] = '2';
    char[32] kat_tree = {
        0x75, 0xc7, 0x66, 0xc1, 0x6f, 0x50, 0xc5, 0x49,
        0xb9, 0xc1, 0xb5, 0x40, 0xb6, 0x3b, 0x3c, 0xc7,
        0x3e, 0x23, 0x25, 0x61, 0x39, 0xd7, 0x34, 0x4b,
        0x5a, 0x53, 0x5a, 0x71, 0xd1, 0x6a, 0x37, 0xf0,
    };
    k12::k12_hash(&g_msg[0], 83521, &g_custom[0], 3, &g_out[0], 32, &g_tree);
    if (!check_hex32(&g_out[0], kat_tree)) return 0xDEAD0002;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    uint err = verify_kat();
    if (err != 0) return (ulong)err;

    ulong acc = 14695981039346656037;
    ulong rng = 0x517cc1b727220a95;

    // Synthesize deterministic 88KB input corpus
    for (usz i = 0; i < MAX_MSG; i += 8) {
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        for (usz b = 0; b < 8 && (i + b) < MAX_MSG; b++) {
            g_msg[i + b] = (char)(rng >> (b * 8));
        }
    }

    // Exercise single-chunk, exact boundary (8192), and multi-chunk tree-hashing XOF modes
    usz[6] msg_lens = { 512, 8190, 8192, 16384, 49152, 88000 };
    usz[6] out_lens = { 32, 64, 128, 256, 512, 1024 };

    for (usz round = 0; round < 6; round++) {
        usz clen = 4 + round * 7;
        for (usz j = 0; j < clen; j++) {
            ichar s = (ichar)((round * 31 + j * 13) & 0xff);
            // Sign-extended bias into customization buffer
            int biased = (int)s + 128;
            g_custom[j] = (char)(biased & 0xff);
        }

        // Copy slice via bulk-memory into shifted workspace or hash directly
        k12::k12_hash(&g_msg[round * 17], msg_lens[round], &g_custom[0], clen, &g_out[0], out_lens[round], &g_tree);
        acc = fnv1a_bytes(acc, &g_out[0], out_lens[round]);
        acc = fnv1a_u64(acc, (ulong)msg_lens[round]);
    }

    return acc;
}
