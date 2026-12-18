module main;

import gif;
import encoder;

gif::GifState g_gif;
encoder::LzwEncoder g_enc;
char[65536] g_gif_stream;

fn bool verify_golden_kat(ulong* hash) {
    // Hand-assembled canonical 1-frame 2x2 GIF89a with GCE transparency (idx 0):
    // Clear(4)=100 [3b], px0(1)=001 [3b], px1(2)=010 [3b], px2(3)=011 [3b -> bump to 4b],
    // px3(0)=0000 [4b], EOI(5)=0101 [4b] -> 20 bits LSB-first: 0x8C, 0x06, 0x05
    char[50] kat = {
        'G','I','F','8','9','a',
        0x02, 0x00, 0x02, 0x00,
        0x91, 0x00, 0x00,
        0x10, 0x20, 0x30, // 0
        0xFF, 0x00, 0x00, // 1: red
        0x00, 0xFF, 0x00, // 2: green
        0x00, 0x00, 0xFF, // 3: blue
        0x21, 0xF9, 0x04, 0x01, 0x00, 0x00, 0x00, 0x00, // trans=idx 0
        0x2C, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x02, 0x00, 0x00,
        0x02,
        0x03, 0x8C, 0x06, 0x05,
        0x00, 0x3B
    };
    ulong h = 14695981039346656037;
    if (!gif::decode_gif89a(&g_gif, &kat[0], 50, &h)) {
        return false;
    }
    // Check pixels: (0,0)=red, (1,0)=green, (0,1)=blue, (1,1)=transparent (0,0,0,0)
    if (g_gif.canvas[0] != 0xFF || g_gif.canvas[3] != 0xFF) return false;
    if (g_gif.canvas[5] != 0xFF || g_gif.canvas[7] != 0xFF) return false;
    if (g_gif.canvas[10] != 0xFF || g_gif.canvas[11] != 0xFF) return false;
    if (g_gif.canvas[15] != 0x00) return false;
    *hash ^= h;
    return true;
}

fn uint benchmark() @export("benchmark") {
    ulong hash = 14695981039346656037;
    if (!verify_golden_kat(&hash)) {
        return 0xDEAD0001u;
    }

    uint[4] widths = { 32, 48, 64, 64 };
    uint[4] heights = { 32, 48, 48, 64 };
    uint[4] frames = { 4, 5, 5, 6 };

    for (uint round = 0; round < 6; round++) {
        uint w = widths[round & 3u];
        uint h = heights[round & 3u];
        uint nf = frames[round & 3u];

        uint gif_len = encoder::build_animated_gif(
            &g_enc, &g_gif_stream[0], 65536, w, h, nf, round + 1u
        );
        if (gif_len == 0) return 0xDEAD0002u;

        if (!gif::decode_gif89a(&g_gif, &g_gif_stream[0], gif_len, &hash)) {
            return 0xDEAD0003u ^ round;
        }
        if (g_gif.frame_count != nf) {
            return 0xDEAD0004u ^ round;
        }
        hash ^= ((ulong)g_gif.total_resets << 16u) ^ (ulong)gif_len;
        hash *= 1099511628211;
    }

    return (uint)(hash ^ (hash >> 32));
}
