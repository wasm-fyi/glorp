module corpus;

import math_fixed;

@nogc nothrow:

enum BLOCK_SIZE = 512;
enum NUM_BLOCKS = 4;

private size_t appendStr(ubyte* dst, size_t pos, size_t cap, const(char)[] s) {
    for (size_t i = 0; i < s.length && pos < cap; i++) {
        dst[pos++] = cast(ubyte)s[i];
    }
    return pos;
}

private size_t appendUint(ubyte* dst, size_t pos, size_t cap, uint v) {
    char[12] tmp;
    int n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0 && n < 12) {
            tmp[n++] = cast(char)('0' + (v % 10));
            v /= 10;
        }
    }
    for (int i = n - 1; i >= 0 && pos < cap; i--) {
        dst[pos++] = cast(ubyte)tmp[i];
    }
    return pos;
}

/* Generate 4 realistic, distinct compression corpora of BLOCK_SIZE bytes each */
size_t generateCorpusBlock(int block_id, ubyte* dst, size_t cap) {
    size_t pos = 0;
    if (block_id == 0) {
        /* Structured JSON event stream */
        static immutable string[4] hosts = ["edge-01", "edge-02", "core-04", "core-07"];
        static immutable string[4] paths = ["/api/v3/compress", "/api/v3/predict", "/api/v3/metrics", "/api/v3/status"];
        uint seq = 1000;
        while (pos < cap) {
            pos = appendStr(dst, pos, cap, "{\"ts\":");
            pos = appendUint(dst, pos, cap, 1734500000u + seq * 13u);
            pos = appendStr(dst, pos, cap, ",\"host\":\"");
            pos = appendStr(dst, pos, cap, hosts[seq & 3]);
            pos = appendStr(dst, pos, cap, "\",\"path\":\"");
            pos = appendStr(dst, pos, cap, paths[(seq >> 1) & 3]);
            pos = appendStr(dst, pos, cap, "\",\"ms\":");
            pos = appendUint(dst, pos, cap, 12u + ((seq * 7u) & 31u));
            pos = appendStr(dst, pos, cap, ",\"ok\":true}\n");
            seq++;
        }
    } else if (block_id == 1) {
        /* C/Wasm-style compiler source code */
        uint fn = 0;
        while (pos < cap) {
            pos = appendStr(dst, pos, cap, "static int eval_node_");
            pos = appendUint(dst, pos, cap, fn & 7u);
            pos = appendStr(dst, pos, cap, "(int x, int y) {\n  int acc = x * 3 + y;\n  if (acc > ");
            pos = appendUint(dst, pos, cap, 64u + (fn & 15u) * 8u);
            pos = appendStr(dst, pos, cap, ") return acc ^ 0x55;\n  return acc + eval_node_");
            pos = appendUint(dst, pos, cap, (fn + 1u) & 7u);
            pos = appendStr(dst, pos, cap, "(x - 1, y);\n}\n");
            fn++;
        }
    } else if (block_id == 2) {
        /* Technical English prose with repeated domain vocabulary */
        static immutable string[6] sentences = [
            "Context mixing blends predictions from multiple statistical models using logistic regression. ",
            "Each bit probability is stretched into log-odds space before combining with the online LSTM. ",
            "Adaptive probability maps refine the blended estimate prior to arithmetic range coding. ",
            "Memory64 sparse hash tables index higher-order byte contexts across sixty-four bit offsets. ",
            "Lossless decompression replays identical context updates to reconstruct every original byte. ",
            "Truncated backpropagation updates recurrent gate weights online after each symbol completes. "
        ];
        uint idx = 0;
        while (pos < cap) {
            pos = appendStr(dst, pos, cap, sentences[idx % 6]);
            idx++;
        }
    } else {
        /* Structured binary telemetry frames with correlated deltas & repeating headers */
        uint frame = 0;
        int temp = 2150;
        int press = 10132;
        ulong rng = 0x123456789ABCDEF0UL;
        while (pos < cap) {
            rng = mixHash64(rng + frame);
            temp += cast(int)(rng & 7) - 3;
            press += cast(int)((rng >> 4) & 3) - 1;
            ubyte[16] pkt;
            pkt[0] = 0xAA; pkt[1] = 0x55;
            pkt[2] = cast(ubyte)(frame & 0xFF);
            pkt[3] = cast(ubyte)((frame >> 8) & 0xFF);
            pkt[4] = cast(ubyte)(temp & 0xFF);
            pkt[5] = cast(ubyte)((temp >> 8) & 0xFF);
            pkt[6] = cast(ubyte)(press & 0xFF);
            pkt[7] = cast(ubyte)((press >> 8) & 0xFF);
            pkt[8] = cast(ubyte)(frame & 3);
            pkt[9] = 0x01;
            pkt[10] = cast(ubyte)((temp ^ press) & 0xFF);
            pkt[11] = cast(ubyte)(0x40 + (frame & 15));
            pkt[12] = 0x00; pkt[13] = 0x00;
            pkt[14] = 0x0D; pkt[15] = 0x0A;
            for (int k = 0; k < 16 && pos < cap; k++) {
                dst[pos++] = pkt[k];
            }
            frame++;
        }
    }
    return pos;
}
