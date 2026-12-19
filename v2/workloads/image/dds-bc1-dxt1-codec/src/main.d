module main;

import bc_codec;

extern(C) @nogc nothrow:

enum uint IMG_W = 64;
enum uint IMG_H = 64;
enum uint BLOCKS_X = IMG_W / 4; // 16
enum uint BLOCKS_Y = IMG_H / 4; // 16
enum uint NUM_BLOCKS = BLOCKS_X * BLOCKS_Y; // 256

__gshared ubyte[IMG_W * IMG_H * 4] g_srcRgba;
__gshared ubyte[IMG_W * IMG_H * 4] g_decRgba;
__gshared ubyte[128 + NUM_BLOCKS * 8]  g_ddsBc1;
__gshared ubyte[128 + NUM_BLOCKS * 16] g_ddsBc3;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private void synthesizeTexture(uint variant) {
    for (uint y = 0; y < IMG_H; y++) {
        for (uint x = 0; x < IMG_W; x++) {
            uint off = (y * IMG_W + x) * 4;
            int dx = cast(int)x - 32;
            int dy = cast(int)y - 32;
            int r2 = dx * dx + dy * dy;

            int r = ((x * 4 + y * 2 + variant * 19) & 255);
            int g = ((y * 4 + ((x ^ y) * 3) + variant * 11) & 255);
            int b = (((x + y) * 2 + ((x * y) >> 3)) & 255);
            ubyte a = 255;

            if (r2 < 400) {
                // Smooth radial specular highlight + soft alpha falloff
                r = 240 - (r2 >> 2);
                g = 180 - (r2 >> 3);
                b = 90 + (r2 >> 2);
                a = cast(ubyte)(255 - (r2 >> 2));
            } else if (((x >> 3) ^ (y >> 3)) & 1) {
                // High-contrast normal/albedo block detail
                r = (r + 80) & 255;
                g = (g + 40) & 255;
                if (variant == 0 && x >= 44 && y >= 44) a = 0; // Punchthrough cutout region
            }

            g_srcRgba[off + 0] = cast(ubyte)r;
            g_srcRgba[off + 1] = cast(ubyte)g;
            g_srcRgba[off + 2] = cast(ubyte)b;
            g_srcRgba[off + 3] = a;
        }
    }
}

private void extractBlock4x4(uint bx, uint by, ubyte* blockRgba) {
    for (uint py = 0; py < 4; py++) {
        uint srcRow = ((by * 4 + py) * IMG_W + bx * 4) * 4;
        uint dstRow = py * 16;
        for (uint k = 0; k < 16; k++) {
            blockRgba[dstRow + k] = g_srcRgba[srcRow + k];
        }
    }
}

private void storeBlock4x4(uint bx, uint by, const ubyte* blockRgba) {
    for (uint py = 0; py < 4; py++) {
        uint dstRow = ((by * 4 + py) * IMG_W + bx * 4) * 4;
        uint srcRow = py * 16;
        for (uint k = 0; k < 16; k++) {
            g_decRgba[dstRow + k] = blockRgba[srcRow + k];
        }
    }
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    ubyte[64] blockIn;
    ubyte[64] blockOut;

    // Pass 1: BC1 (DXT1) with punchthrough alpha test
    synthesizeTexture(0);
    uint fourCcDxt1 = cast(uint)'D' | (cast(uint)'X' << 8) | (cast(uint)'T' << 16) | (cast(uint)'1' << 24);
    writeDdsHeader(g_ddsBc1.ptr, IMG_W, IMG_H, fourCcDxt1, NUM_BLOCKS * 8);

    ulong sqErrBc1 = 0;
    for (uint by = 0; by < BLOCKS_Y; by++) {
        for (uint bx = 0; bx < BLOCKS_X; bx++) {
            extractBlock4x4(bx, by, blockIn.ptr);
            BC1Block enc = encodeBc1Block(blockIn.ptr, true);
            uint dstOff = 128 + (by * BLOCKS_X + bx) * 8;
            g_ddsBc1[dstOff + 0] = cast(ubyte)(enc.c0 & 0xFF);
            g_ddsBc1[dstOff + 1] = cast(ubyte)((enc.c0 >> 8) & 0xFF);
            g_ddsBc1[dstOff + 2] = cast(ubyte)(enc.c1 & 0xFF);
            g_ddsBc1[dstOff + 3] = cast(ubyte)((enc.c1 >> 8) & 0xFF);
            g_ddsBc1[dstOff + 4] = cast(ubyte)(enc.indices & 0xFF);
            g_ddsBc1[dstOff + 5] = cast(ubyte)((enc.indices >> 8) & 0xFF);
            g_ddsBc1[dstOff + 6] = cast(ubyte)((enc.indices >> 16) & 0xFF);
            g_ddsBc1[dstOff + 7] = cast(ubyte)((enc.indices >> 24) & 0xFF);

            decodeBc1Block(&enc, blockOut.ptr, true);
            storeBlock4x4(bx, by, blockOut.ptr);
        }
    }

    for (uint i = 0; i < IMG_W * IMG_H * 4; i++) {
        int d = cast(int)g_srcRgba[i] - cast(int)g_decRgba[i];
        sqErrBc1 += cast(ulong)(d * d);
        h = fnv1a64(h, g_decRgba[i]);
    }
    if (sqErrBc1 > 20_000_000UL) return 0xDEAD0001UL;
    for (uint i = 0; i < g_ddsBc1.length; i += 4) {
        uint w = g_ddsBc1[i] | (g_ddsBc1[i+1] << 8) | (g_ddsBc1[i+2] << 16) | (g_ddsBc1[i+3] << 24);
        h = fnv1a64(h, w);
    }

    // Pass 2: BC3 (DXT5) smooth RGBA compression
    synthesizeTexture(1);
    uint fourCcDxt5 = cast(uint)'D' | (cast(uint)'X' << 8) | (cast(uint)'T' << 16) | (cast(uint)'5' << 24);
    writeDdsHeader(g_ddsBc3.ptr, IMG_W, IMG_H, fourCcDxt5, NUM_BLOCKS * 16);

    ulong sqErrBc3 = 0;
    for (uint by = 0; by < BLOCKS_Y; by++) {
        for (uint bx = 0; bx < BLOCKS_X; bx++) {
            extractBlock4x4(bx, by, blockIn.ptr);
            BC3Block enc = encodeBc3Block(blockIn.ptr);
            uint dstOff = 128 + (by * BLOCKS_X + bx) * 16;
            g_ddsBc3[dstOff + 0] = enc.a0;
            g_ddsBc3[dstOff + 1] = enc.a1;
            for (uint k = 0; k < 6; k++) g_ddsBc3[dstOff + 2 + k] = enc.alphaIdx[k];
            g_ddsBc3[dstOff + 8] = cast(ubyte)(enc.color.c0 & 0xFF);
            g_ddsBc3[dstOff + 9] = cast(ubyte)((enc.color.c0 >> 8) & 0xFF);
            g_ddsBc3[dstOff + 10] = cast(ubyte)(enc.color.c1 & 0xFF);
            g_ddsBc3[dstOff + 11] = cast(ubyte)((enc.color.c1 >> 8) & 0xFF);
            g_ddsBc3[dstOff + 12] = cast(ubyte)(enc.color.indices & 0xFF);
            g_ddsBc3[dstOff + 13] = cast(ubyte)((enc.color.indices >> 8) & 0xFF);
            g_ddsBc3[dstOff + 14] = cast(ubyte)((enc.color.indices >> 16) & 0xFF);
            g_ddsBc3[dstOff + 15] = cast(ubyte)((enc.color.indices >> 24) & 0xFF);

            decodeBc3Block(&enc, blockOut.ptr);
            storeBlock4x4(bx, by, blockOut.ptr);
        }
    }

    for (uint i = 0; i < IMG_W * IMG_H * 4; i++) {
        int d = cast(int)g_srcRgba[i] - cast(int)g_decRgba[i];
        sqErrBc3 += cast(ulong)(d * d);
        h = fnv1a64(h, g_decRgba[i]);
    }
    if (sqErrBc3 > 20_000_000UL) return 0xDEAD0002UL;
    for (uint i = 0; i < g_ddsBc3.length; i += 4) {
        uint w = g_ddsBc3[i] | (g_ddsBc3[i+1] << 8) | (g_ddsBc3[i+2] << 16) | (g_ddsBc3[i+3] << 24);
        h = fnv1a64(h, w);
    }

    h = fnv1a64(h, sqErrBc1);
    h = fnv1a64(h, sqErrBc3);
    return h;
}
