module bc_codec;

import core.simd;
import pca_simd;

extern(C) @nogc nothrow:

struct BC1Block {
    ushort c0;
    ushort c1;
    uint indices;
}

struct BC3Block {
    ubyte a0;
    ubyte a1;
    ubyte[6] alphaIdx;
    BC1Block color;
}

private void buildBc1Palette(ushort raw0, ushort raw1, bool forceThreeColor, float4* pal) {
    float4 p0 = unpackRgb565(raw0);
    float4 p1 = unpackRgb565(raw1);
    pal[0] = p0;
    pal[1] = p1;
    if (!forceThreeColor && raw0 > raw1) {
        pal[2] = (p0 * f4(2.0f, 2.0f, 2.0f, 0.0f) + p1) * f4(1.0f / 3.0f, 1.0f / 3.0f, 1.0f / 3.0f, 0.0f);
        pal[3] = (p0 + p1 * f4(2.0f, 2.0f, 2.0f, 0.0f)) * f4(1.0f / 3.0f, 1.0f / 3.0f, 1.0f / 3.0f, 0.0f);
        pal[2].array[3] = 255.0f;
        pal[3].array[3] = 255.0f;
    } else {
        pal[2] = (p0 + p1) * f4(0.5f, 0.5f, 0.5f, 0.0f);
        pal[2].array[3] = 255.0f;
        pal[3] = f4splat(0.0f);
    }
}

BC1Block encodeBc1Block(const ubyte* rgba4x4, bool allowPunchthrough) {
    float4[16] pixels;
    ubyte[16] alphas;
    uint activeMask = 0;
    bool hasCutout = false;

    for (uint i = 0; i < 16; i++) {
        ubyte r = rgba4x4[i * 4 + 0];
        ubyte g = rgba4x4[i * 4 + 1];
        ubyte b = rgba4x4[i * 4 + 2];
        ubyte a = rgba4x4[i * 4 + 3];
        pixels[i] = f4(cast(float)r, cast(float)g, cast(float)b, 255.0f);
        alphas[i] = a;
        if (allowPunchthrough && a < 128) {
            hasCutout = true;
        } else {
            activeMask |= (1u << i);
        }
    }

    if (activeMask == 0) {
        return BC1Block(0, 0, 0xFFFFFFFFu);
    }

    BlockEndpoints ep = fitPcaEndpoints(pixels.ptr, activeMask);
    ushort q0 = packRgb565(ep.c0);
    ushort q1 = packRgb565(ep.c1);

    if (hasCutout) {
        if (q0 > q1) { ushort t = q0; q0 = q1; q1 = t; }
    } else {
        if (q0 < q1) { ushort t = q0; q0 = q1; q1 = t; }
    }

    float4[4] pal;
    buildBc1Palette(q0, q1, hasCutout, pal.ptr);
    float bestErr;
    uint bestIdx = quantizeIndicesSimd(pixels.ptr, pal.ptr, hasCutout ? 3u : 4u, hasCutout, alphas.ptr, bestErr);

    // 2 rounds of least-squares endpoint refinement
    if (q0 != q1) {
        for (uint pass = 0; pass < 2; pass++) {
            BlockEndpoints refEp = refineEndpointsLeastSquares(pixels.ptr, bestIdx, !hasCutout, alphas.ptr, hasCutout);
            ushort r0 = packRgb565(refEp.c0);
            ushort r1 = packRgb565(refEp.c1);
            if (hasCutout) {
                if (r0 > r1) { ushort t = r0; r0 = r1; r1 = t; }
            } else {
                if (r0 < r1) { ushort t = r0; r0 = r1; r1 = t; }
            }
            if (r0 == q0 && r1 == q1) break;
            float4[4] rPal;
            buildBc1Palette(r0, r1, hasCutout, rPal.ptr);
            float rErr;
            uint rIdx = quantizeIndicesSimd(pixels.ptr, rPal.ptr, hasCutout ? 3u : 4u, hasCutout, alphas.ptr, rErr);
            if (rErr < bestErr) {
                bestErr = rErr;
                q0 = r0;
                q1 = r1;
                bestIdx = rIdx;
            }
        }
    }

    return BC1Block(q0, q1, bestIdx);
}

void decodeBc1Block(const BC1Block* blk, ubyte* outRgba4x4, bool punchthrough) {
    float4[4] pal;
    bool threeColor = blk.c0 <= blk.c1;
    buildBc1Palette(blk.c0, blk.c1, threeColor, pal.ptr);

    for (uint i = 0; i < 16; i++) {
        uint idx = (blk.indices >> (i * 2)) & 3u;
        float4 c = pal[idx];
        outRgba4x4[i * 4 + 0] = cast(ubyte)(c.array[0] + 0.5f);
        outRgba4x4[i * 4 + 1] = cast(ubyte)(c.array[1] + 0.5f);
        outRgba4x4[i * 4 + 2] = cast(ubyte)(c.array[2] + 0.5f);
        outRgba4x4[i * 4 + 3] = (punchthrough && threeColor && idx == 3u) ? 0 : 255;
    }
}

/// Encodes 4x4 alpha plane using BC3/DXT5 8-level interpolated endpoints + 48-bit 3-bit indices.
BC3Block encodeBc3Block(const ubyte* rgba4x4) {
    BC3Block outBlk;
    ubyte[16] alphas;
    ubyte minA = 255, maxA = 0;
    ubyte minInner = 255, maxInner = 0;

    for (uint i = 0; i < 16; i++) {
        ubyte a = rgba4x4[i * 4 + 3];
        alphas[i] = a;
        if (a < minA) minA = a;
        if (a > maxA) maxA = a;
        if (a > 0 && a < 255) {
            if (a < minInner) minInner = a;
            if (a > maxInner) maxInner = a;
        }
    }

    ubyte[8] aPal;
    if (minA == 0 && maxA == 255 && minInner <= maxInner && (minInner > 16 || maxInner < 239)) {
        // 6-interpolated + exact 0/255 mode (a0 <= a1)
        outBlk.a0 = minInner;
        outBlk.a1 = maxInner;
        aPal[0] = outBlk.a0;
        aPal[1] = outBlk.a1;
        for (uint k = 1; k <= 4; k++) {
            aPal[1 + k] = cast(ubyte)(((5 - k) * outBlk.a0 + k * outBlk.a1) / 5);
        }
        aPal[6] = 0;
        aPal[7] = 255;
    } else {
        // Standard 8-level interpolated mode (a0 > a1, or equal)
        outBlk.a0 = maxA;
        outBlk.a1 = minA;
        aPal[0] = outBlk.a0;
        aPal[1] = outBlk.a1;
        if (outBlk.a0 > outBlk.a1) {
            for (uint k = 1; k <= 6; k++) {
                aPal[1 + k] = cast(ubyte)(((7 - k) * outBlk.a0 + k * outBlk.a1) / 7);
            }
        } else {
            for (uint k = 2; k < 8; k++) aPal[k] = outBlk.a0;
        }
    }

    ulong packedIdx = 0;
    for (uint i = 0; i < 16; i++) {
        int a = alphas[i];
        uint bestK = 0;
        int bestD = 1_000_000;
        for (uint k = 0; k < 8; k++) {
            int d = a - cast(int)aPal[k];
            int d2 = d * d;
            if (d2 < bestD) {
                bestD = d2;
                bestK = k;
            }
        }
        packedIdx |= (cast(ulong)bestK) << (i * 3);
    }

    for (uint b = 0; b < 6; b++) {
        outBlk.alphaIdx[b] = cast(ubyte)((packedIdx >> (b * 8)) & 0xFF);
    }

    // BC3 always uses 4-color RGB block (no punchthrough alpha in color block)
    outBlk.color = encodeBc1Block(rgba4x4, false);
    return outBlk;
}

void decodeBc3Block(const BC3Block* blk, ubyte* outRgba4x4) {
    decodeBc1Block(&blk.color, outRgba4x4, false);

    ubyte[8] aPal;
    aPal[0] = blk.a0;
    aPal[1] = blk.a1;
    if (blk.a0 > blk.a1) {
        for (uint k = 1; k <= 6; k++) {
            aPal[1 + k] = cast(ubyte)(((7 - k) * blk.a0 + k * blk.a1) / 7);
        }
    } else {
        for (uint k = 1; k <= 4; k++) {
            aPal[1 + k] = cast(ubyte)(((5 - k) * blk.a0 + k * blk.a1) / 5);
        }
        aPal[6] = 0;
        aPal[7] = 255;
    }

    ulong packedIdx = 0;
    for (uint b = 0; b < 6; b++) {
        packedIdx |= (cast(ulong)blk.alphaIdx[b]) << (b * 8);
    }
    for (uint i = 0; i < 16; i++) {
        uint idx = cast(uint)((packedIdx >> (i * 3)) & 7u);
        outRgba4x4[i * 4 + 3] = aPal[idx];
    }
}

/// Writes a standard 128-byte DirectDraw Surface (DDS) header.
void writeDdsHeader(ubyte* dst, uint width, uint height, uint fourCC, uint pitchOrLinearSize) {
    for (uint i = 0; i < 128; i++) dst[i] = 0;
    // "DDS " magic
    dst[0] = 'D'; dst[1] = 'D'; dst[2] = 'S'; dst[3] = ' ';
    // dwSize = 124
    dst[4] = 124;
    // dwFlags = CAPS | HEIGHT | WIDTH | PIXELFORMAT | LINEARSIZE (0x81007)
    dst[8] = 0x07; dst[9] = 0x10; dst[10] = 0x08; dst[11] = 0x00;
    // dwHeight
    dst[12] = cast(ubyte)(height & 0xFF);
    dst[13] = cast(ubyte)((height >> 8) & 0xFF);
    // dwWidth
    dst[16] = cast(ubyte)(width & 0xFF);
    dst[17] = cast(ubyte)((width >> 8) & 0xFF);
    // dwPitchOrLinearSize
    dst[20] = cast(ubyte)(pitchOrLinearSize & 0xFF);
    dst[21] = cast(ubyte)((pitchOrLinearSize >> 8) & 0xFF);
    dst[22] = cast(ubyte)((pitchOrLinearSize >> 16) & 0xFF);
    // ddspf.dwSize = 32 at offset 76
    dst[76] = 32;
    // ddspf.dwFlags = DDPF_FOURCC (0x4) at offset 80
    dst[80] = 4;
    // ddspf.dwFourCC at offset 84
    dst[84] = cast(ubyte)(fourCC & 0xFF);
    dst[85] = cast(ubyte)((fourCC >> 8) & 0xFF);
    dst[86] = cast(ubyte)((fourCC >> 16) & 0xFF);
    dst[87] = cast(ubyte)((fourCC >> 24) & 0xFF);
    // dwCaps = DDSCAPS_TEXTURE (0x1000) at offset 108
    dst[109] = 0x10;
}
