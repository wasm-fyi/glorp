module main;

import pcx;

extern(C) @nogc nothrow:

private enum uint MAX_DIM = 64;
private enum uint MAX_RGBA = MAX_DIM * MAX_DIM * 4;
private enum uint MAX_PLANAR = MAX_DIM * MAX_DIM * 3;
private enum uint MAX_STREAM = 65536;

private __gshared ubyte[MAX_PLANAR] g_planar;
private __gshared ubyte[MAX_STREAM] g_stream;
private __gshared ubyte[MAX_RGBA] g_rgba;
private __gshared ubyte[MAX_DIM * 4] g_scratch;
private __gshared ubyte[48] g_egaPal;
private __gshared ubyte[768] g_vgaPal;

private ulong fnv1a64Bytes(ulong h, const(ubyte)* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64U32(ulong h, uint v) {
    h ^= cast(ulong)v;
    h *= 1099511628211UL;
    return h;
}

private void initPalettes() {
    // Classic 16-color EGA/CGA RGBI palette
    static immutable ubyte[48] EGA16 = [
        0,0,0,       0,0,170,     0,170,0,     0,170,170,
        170,0,0,     170,0,170,   170,85,0,    170,170,170,
        85,85,85,    85,85,255,   85,255,85,   85,255,255,
        255,85,85,   255,85,255,  255,255,85,  255,255,255
    ];
    for (uint i = 0; i < 48; i++) g_egaPal[i] = EGA16[i];

    // 6x6x6 RGB cube + 40-step grayscale ramp for 256-color VGA palette
    for (uint i = 0; i < 216; i++) {
        uint r = (i / 36) * 51;
        uint g = ((i / 6) % 6) * 51;
        uint b = (i % 6) * 51;
        g_vgaPal[i * 3 + 0] = cast(ubyte)r;
        g_vgaPal[i * 3 + 1] = cast(ubyte)g;
        g_vgaPal[i * 3 + 2] = cast(ubyte)b;
    }
    for (uint i = 216; i < 256; i++) {
        ubyte g = cast(ubyte)(((i - 216) * 255) / 39);
        g_vgaPal[i * 3 + 0] = g;
        g_vgaPal[i * 3 + 1] = g;
        g_vgaPal[i * 3 + 2] = g;
    }
}

ulong benchmark() {
    initPalettes();
    ulong hash = 14695981039346656037UL;
    PcxHeader hdr;

    // 1. 4-plane EGA 1-bpp (64x64) with RLE runs and 0xC0+ literal escaping
    {
        const uint w = 64, h = 64;
        const ushort bpl = 8; // 64 / 8 = 8 bytes per plane
        const uint stride = 4 * bpl;
        for (uint i = 0; i < h * stride; i++) g_planar[i] = 0;

        for (uint y = 0; y < h; y++) {
            for (uint x = 0; x < w; x++) {
                // Checkerboard + diagonal stripes + high-bit byte patterns (>= 0xC0)
                uint idx = (((x >> 2) + (y >> 2)) & 3) | (((x ^ y) >> 3) & 12);
                if (y >= 20 && y < 36 && x >= 16 && x < 48) idx = 14; // flat yellow run
                idx &= 15;
                uint byteOff = x >> 3;
                ubyte mask = cast(ubyte)(1 << (7 - (x & 7)));
                for (uint p = 0; p < 4; p++) {
                    if ((idx >> p) & 1) {
                        g_planar[y * stride + p * bpl + byteOff] |= mask;
                    }
                }
            }
        }
        uint encLen = pcxEncode(&g_planar[0], w, h, 1, 4, bpl, &g_egaPal[0], null, &g_stream[0], MAX_STREAM);
        bool ok = pcxDecodeToRgba8(&g_stream[0], encLen, &g_rgba[0], MAX_RGBA, &g_scratch[0], g_scratch.length, hdr);
        hash = fnv1a64U32(hash, ok ? 1 : 0);
        hash = fnv1a64U32(hash, encLen);
        hash = fnv1a64Bytes(hash, &g_rgba[0], w * h * 4);
    }

    // 2. 8-bit 1-plane 256-color VGA PCX (64x64) with 0x0C palette footer
    {
        const uint w = 64, h = 64;
        const ushort bpl = 64;
        for (uint y = 0; y < h; y++) {
            for (uint x = 0; x < w; x++) {
                uint c;
                if (((x - 32) * (x - 32) + (y - 32) * (y - 32)) < 256) {
                    // Exercise >= 0xC0 palette indices heavily (grayscale ramp 216..255)
                    c = 216 + ((x + y) % 40);
                } else {
                    c = ((x * 5 + y * 3) / 4) % 216;
                }
                g_planar[y * bpl + x] = cast(ubyte)c;
            }
        }
        uint encLen = pcxEncode(&g_planar[0], w, h, 8, 1, bpl, &g_egaPal[0], &g_vgaPal[0], &g_stream[0], MAX_STREAM);
        bool ok = pcxDecodeToRgba8(&g_stream[0], encLen, &g_rgba[0], MAX_RGBA, &g_scratch[0], g_scratch.length, hdr);
        hash = fnv1a64U32(hash, ok ? 1 : 0);
        hash = fnv1a64U32(hash, encLen);
        hash = fnv1a64Bytes(hash, &g_rgba[0], w * h * 4);
    }

    // 3. 1-bit monochrome (64x64)
    {
        const uint w = 64, h = 64;
        const ushort bpl = 8;
        for (uint y = 0; y < h; y++) {
            for (uint bx = 0; bx < bpl; bx++) {
                g_planar[y * bpl + bx] = ((y & 4) != 0) ? 0xC3 : 0x3C;
            }
        }
        uint encLen = pcxEncode(&g_planar[0], w, h, 1, 1, bpl, null, null, &g_stream[0], MAX_STREAM);
        bool ok = pcxDecodeToRgba8(&g_stream[0], encLen, &g_rgba[0], MAX_RGBA, &g_scratch[0], g_scratch.length, hdr);
        hash = fnv1a64U32(hash, ok ? 1 : 0);
        hash = fnv1a64U32(hash, encLen);
        hash = fnv1a64Bytes(hash, &g_rgba[0], w * h * 4);
    }

    // 4. 24-bit 3-plane RGB (48x48)
    {
        const uint w = 48, h = 48;
        const ushort bpl = 48;
        const uint stride = 3 * bpl;
        for (uint y = 0; y < h; y++) {
            for (uint x = 0; x < w; x++) {
                g_planar[y * stride + 0 * bpl + x] = cast(ubyte)(x * 5);
                g_planar[y * stride + 1 * bpl + x] = cast(ubyte)(y * 5);
                g_planar[y * stride + 2 * bpl + x] = cast(ubyte)(0xC0 + ((x ^ y) & 0x3F));
            }
        }
        uint encLen = pcxEncode(&g_planar[0], w, h, 8, 3, bpl, null, null, &g_stream[0], MAX_STREAM);
        bool ok = pcxDecodeToRgba8(&g_stream[0], encLen, &g_rgba[0], MAX_RGBA, &g_scratch[0], g_scratch.length, hdr);
        hash = fnv1a64U32(hash, ok ? 1 : 0);
        hash = fnv1a64U32(hash, encLen);
        hash = fnv1a64Bytes(hash, &g_rgba[0], w * h * 4);
    }

    return hash;
}
