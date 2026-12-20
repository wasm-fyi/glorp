module pcx;

extern(C) @nogc nothrow:

struct PcxHeader {
    ubyte manufacturer; // 0x0A
    ubyte versionNum;   // 0, 2, 3, 4, 5
    ubyte encoding;     // 1 = RLE
    ubyte bpp;          // 1, 2, 4, 8
    ushort xmin, ymin;
    ushort xmax, ymax;
    ushort hres, vres;
    ubyte[48] egaPalette;
    ubyte reserved;
    ubyte nPlanes;
    ushort bytesPerLine;
    ushort paletteType;
    ushort hScreenSize;
    ushort vScreenSize;
    uint width;
    uint height;
}

private ushort readU16LE(const(ubyte)* p) {
    return cast(ushort)(p[0] | (cast(ushort)p[1] << 8));
}

private void writeU16LE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v & 0xFF);
    p[1] = cast(ubyte)((v >> 8) & 0xFF);
}

/// Encode raw planar scanlines (nPlanes * bytesPerLine bytes per row) into a ZSoft PCX stream.
uint pcxEncode(
    const(ubyte)* planarScanlines,
    uint width,
    uint height,
    ubyte bpp,
    ubyte nPlanes,
    ushort bytesPerLine,
    const(ubyte)* egaPal48,
    const(ubyte)* vgaPal768,
    ubyte* outBuf,
    uint outCap
) {
    if (outCap < 128) return 0;
    for (uint i = 0; i < 128; i++) outBuf[i] = 0;

    outBuf[0] = 0x0A; // ZSoft manufacturer
    outBuf[1] = 5;    // PCX v3.0+ with 256-color palette support
    outBuf[2] = 1;    // RLE encoding
    outBuf[3] = bpp;
    writeU16LE(&outBuf[4], 0);
    writeU16LE(&outBuf[6], 0);
    writeU16LE(&outBuf[8], cast(ushort)(width - 1));
    writeU16LE(&outBuf[10], cast(ushort)(height - 1));
    writeU16LE(&outBuf[12], 72);
    writeU16LE(&outBuf[14], 72);
    if (egaPal48 !is null) {
        for (uint i = 0; i < 48; i++) outBuf[16 + i] = egaPal48[i];
    }
    outBuf[64] = 0;
    outBuf[65] = nPlanes;
    writeU16LE(&outBuf[66], bytesPerLine);
    writeU16LE(&outBuf[68], 1); // color/BW palette

    uint pos = 128;
    const uint totalPlaneBytes = cast(uint)nPlanes * cast(uint)bytesPerLine;

    // ZSoft PCX RLE encodes each scanline independently (never spanning across scanlines).
    for (uint y = 0; y < height; y++) {
        const(ubyte)* row = planarScanlines + y * totalPlaneBytes;
        uint i = 0;
        while (i < totalPlaneBytes) {
            ubyte val = row[i];
            uint run = 1;
            while (i + run < totalPlaneBytes && row[i + run] == val && run < 63) {
                run++;
            }
            if (run > 1 || (val & 0xC0) == 0xC0) {
                if (pos + 2 > outCap) return 0;
                outBuf[pos++] = cast(ubyte)(0xC0 | run);
                outBuf[pos++] = val;
            } else {
                if (pos + 1 > outCap) return 0;
                outBuf[pos++] = val;
            }
            i += run;
        }
    }

    if (bpp == 8 && nPlanes == 1 && vgaPal768 !is null) {
        if (pos + 769 > outCap) return 0;
        outBuf[pos++] = 0x0C;
        for (uint i = 0; i < 768; i++) outBuf[pos++] = vgaPal768[i];
    }
    return pos;
}

bool pcxParseHeader(const(ubyte)* data, uint len, ref PcxHeader hdr) {
    if (len < 128) return false;
    hdr.manufacturer = data[0];
    hdr.versionNum = data[1];
    hdr.encoding = data[2];
    hdr.bpp = data[3];
    if (hdr.manufacturer != 0x0A || hdr.encoding > 1) return false;
    hdr.xmin = readU16LE(&data[4]);
    hdr.ymin = readU16LE(&data[6]);
    hdr.xmax = readU16LE(&data[8]);
    hdr.ymax = readU16LE(&data[10]);
    if (hdr.xmax < hdr.xmin || hdr.ymax < hdr.ymin) return false;
    hdr.hres = readU16LE(&data[12]);
    hdr.vres = readU16LE(&data[14]);
    for (uint i = 0; i < 48; i++) hdr.egaPalette[i] = data[16 + i];
    hdr.reserved = data[64];
    hdr.nPlanes = data[65];
    hdr.bytesPerLine = readU16LE(&data[66]);
    hdr.paletteType = readU16LE(&data[68]);
    hdr.hScreenSize = readU16LE(&data[70]);
    hdr.vScreenSize = readU16LE(&data[72]);
    hdr.width = cast(uint)(hdr.xmax - hdr.xmin) + 1;
    hdr.height = cast(uint)(hdr.ymax - hdr.ymin) + 1;
    if (hdr.nPlanes == 0 || hdr.bytesPerLine == 0) return false;
    return true;
}

/// Decode a ZSoft PCX byte stream into packed RGBA8 pixels.
/// Supports 1-bit mono, 1-bit x 4-plane EGA (16 colors), 4-bit x 1-plane,
/// 8-bit x 1-plane (256-color VGA palette), and 8-bit x 3-plane RGB.
bool pcxDecodeToRgba8(
    const(ubyte)* data,
    uint len,
    ubyte* rgbaOut,
    uint rgbaCap,
    ubyte* scanlineScratch,
    uint scratchCap,
    ref PcxHeader hdr
) {
    if (!pcxParseHeader(data, len, hdr)) return false;
    const uint totalPlaneBytes = cast(uint)hdr.nPlanes * cast(uint)hdr.bytesPerLine;
    if (totalPlaneBytes > scratchCap) return false;
    if (cast(ulong)hdr.width * hdr.height * 4 > rgbaCap) return false;

    // Locate 256-color VGA palette if present (0x0C marker 769 bytes from EOF).
    const(ubyte)* vgaPal = null;
    if (hdr.bpp == 8 && hdr.nPlanes == 1 && hdr.versionNum >= 5 && len >= 128 + 769) {
        if (data[len - 769] == 0x0C) {
            vgaPal = &data[len - 768];
        }
    }

    uint pos = 128;
    const uint dataEnd = (vgaPal !is null) ? (len - 769) : len;

    for (uint y = 0; y < hdr.height; y++) {
        // Unpack RLE or raw bytes for one full planar scanline
        uint outIdx = 0;
        if (hdr.encoding == 1) {
            while (outIdx < totalPlaneBytes) {
                if (pos >= dataEnd) return false;
                ubyte b = data[pos++];
                uint count = 1;
                ubyte val = b;
                if ((b & 0xC0) == 0xC0) {
                    count = b & 0x3F;
                    if (pos >= dataEnd) return false;
                    val = data[pos++];
                    if (count == 0) count = 1;
                }
                for (uint k = 0; k < count && outIdx < totalPlaneBytes; k++) {
                    scanlineScratch[outIdx++] = val;
                }
            }
        } else {
            if (pos + totalPlaneBytes > dataEnd) return false;
            for (uint i = 0; i < totalPlaneBytes; i++) {
                scanlineScratch[i] = data[pos++];
            }
        }

        ubyte* dstRow = rgbaOut + y * hdr.width * 4;
        const uint bpl = hdr.bytesPerLine;

        if (hdr.bpp == 1 && hdr.nPlanes == 1) {
            for (uint x = 0; x < hdr.width; x++) {
                ubyte bit = cast(ubyte)((scanlineScratch[x >> 3] >> (7 - (x & 7))) & 1);
                ubyte c = bit ? 255 : 0;
                dstRow[x * 4 + 0] = c;
                dstRow[x * 4 + 1] = c;
                dstRow[x * 4 + 2] = c;
                dstRow[x * 4 + 3] = 255;
            }
        } else if (hdr.bpp == 1 && hdr.nPlanes == 4) {
            // Recombine 4 EGA bitplanes (LSB in plane 0, MSB in plane 3)
            for (uint x = 0; x < hdr.width; x++) {
                uint byteOff = x >> 3;
                uint shift = 7 - (x & 7);
                uint idx =
                    (((scanlineScratch[0 * bpl + byteOff] >> shift) & 1) << 0) |
                    (((scanlineScratch[1 * bpl + byteOff] >> shift) & 1) << 1) |
                    (((scanlineScratch[2 * bpl + byteOff] >> shift) & 1) << 2) |
                    (((scanlineScratch[3 * bpl + byteOff] >> shift) & 1) << 3);
                uint palOff = idx * 3;
                dstRow[x * 4 + 0] = hdr.egaPalette[palOff + 0];
                dstRow[x * 4 + 1] = hdr.egaPalette[palOff + 1];
                dstRow[x * 4 + 2] = hdr.egaPalette[palOff + 2];
                dstRow[x * 4 + 3] = 255;
            }
        } else if (hdr.bpp == 4 && hdr.nPlanes == 1) {
            for (uint x = 0; x < hdr.width; x++) {
                ubyte packed = scanlineScratch[x >> 1];
                uint idx = (x & 1) == 0 ? (packed >> 4) : (packed & 0x0F);
                uint palOff = idx * 3;
                dstRow[x * 4 + 0] = hdr.egaPalette[palOff + 0];
                dstRow[x * 4 + 1] = hdr.egaPalette[palOff + 1];
                dstRow[x * 4 + 2] = hdr.egaPalette[palOff + 2];
                dstRow[x * 4 + 3] = 255;
            }
        } else if (hdr.bpp == 8 && hdr.nPlanes == 1) {
            for (uint x = 0; x < hdr.width; x++) {
                uint idx = scanlineScratch[x];
                if (vgaPal !is null) {
                    dstRow[x * 4 + 0] = vgaPal[idx * 3 + 0];
                    dstRow[x * 4 + 1] = vgaPal[idx * 3 + 1];
                    dstRow[x * 4 + 2] = vgaPal[idx * 3 + 2];
                } else {
                    dstRow[x * 4 + 0] = cast(ubyte)idx;
                    dstRow[x * 4 + 1] = cast(ubyte)idx;
                    dstRow[x * 4 + 2] = cast(ubyte)idx;
                }
                dstRow[x * 4 + 3] = 255;
            }
        } else if (hdr.bpp == 8 && hdr.nPlanes == 3) {
            for (uint x = 0; x < hdr.width; x++) {
                dstRow[x * 4 + 0] = scanlineScratch[0 * bpl + x];
                dstRow[x * 4 + 1] = scanlineScratch[1 * bpl + x];
                dstRow[x * 4 + 2] = scanlineScratch[2 * bpl + x];
                dstRow[x * 4 + 3] = 255;
            }
        } else {
            return false;
        }
    }
    return true;
}
