module usb_wire;

// Authentic USB 1.1 CRC5 (token), CRC16 (data), bit-stuffing, and NRZI codec

ubyte usbCrc5(uint data11) nothrow @nogc {
    // Polynomial x^5 + x^2 + 1 (reflected 0x14), init 0x1F, LSB-first, inverted output
    uint crc = 0x1Fu;
    foreach (i; 0 .. 11) {
        uint bit = (data11 >> i) & 1u;
        uint cbit = crc & 1u;
        crc >>= 1;
        if (bit ^ cbit) {
            crc ^= 0x14u;
        }
    }
    return cast(ubyte)((~crc) & 0x1Fu);
}

bool usbVerifyCrc5(uint tokenWithCrc16) nothrow @nogc {
    // 11 data bits + 5 CRC bits -> residual should equal 0x0C (MSB-inverted 0x06)
    uint crc = 0x1Fu;
    foreach (i; 0 .. 16) {
        uint bit = (tokenWithCrc16 >> i) & 1u;
        uint cbit = crc & 1u;
        crc >>= 1;
        if (bit ^ cbit) {
            crc ^= 0x14u;
        }
    }
    return crc == 0x0Cu;
}

ushort usbCrc16(const ubyte* data, uint len) nothrow @nogc {
    // Polynomial x^16 + x^15 + x^2 + 1 (reflected 0xA001), init 0xFFFF, inverted output
    uint crc = 0xFFFFu;
    foreach (i; 0 .. len) {
        crc ^= cast(uint)data[i];
        foreach (b; 0 .. 8) {
            if (crc & 1u) {
                crc = (crc >> 1) ^ 0xA001u;
            } else {
                crc >>= 1;
            }
        }
    }
    return cast(ushort)((~crc) & 0xFFFFu);
}

bool usbVerifyCrc16(const ubyte* dataWithCrc, uint totalLen) nothrow @nogc {
    if (totalLen < 2) return false;
    uint crc = 0xFFFFu;
    foreach (i; 0 .. totalLen) {
        crc ^= cast(uint)dataWithCrc[i];
        foreach (b; 0 .. 8) {
            if (crc & 1u) {
                crc = (crc >> 1) ^ 0xA001u;
            } else {
                crc >>= 1;
            }
        }
    }
    // USB CRC16 residual constant is 0xB001
    return crc == 0xB001u;
}

// Serialize bytes LSB-first, apply USB bit-stuffing (insert 0 after six 1s), then NRZI encode
uint nrziBitStuffEncode(const ubyte* bytes, uint len, ubyte* outBits, uint maxOutBits) nothrow @nogc {
    uint outIdx = 0;
    uint ones = 0;
    ubyte level = 1; // Idle J state

    foreach (i; 0 .. len) {
        ubyte b = bytes[i];
        foreach (bitPos; 0 .. 8) {
            ubyte bit = cast(ubyte)((b >> bitPos) & 1u);
            if (outIdx >= maxOutBits) return outIdx;
            if (bit == 0) {
                level ^= 1;
                ones = 0;
            } else {
                ones++;
            }
            outBits[outIdx++] = level;

            if (ones == 6) {
                // Insert stuffed 0 (causes level transition)
                if (outIdx >= maxOutBits) return outIdx;
                level ^= 1;
                outBits[outIdx++] = level;
                ones = 0;
            }
        }
    }
    return outIdx;
}

// Decode NRZI bit stream, unstuff bits, and flag bitstuff errors (7 consecutive 1s)
uint nrziBitStuffDecode(const ubyte* inBits, uint nBits, ubyte* outBytes, uint maxBytes,
                        out bool bitstuffErr, out uint stuffedCount) nothrow @nogc {
    bitstuffErr = false;
    stuffedCount = 0;
    ubyte prevLevel = 1; // Idle J state
    uint ones = 0;
    uint outByteIdx = 0;
    uint outBitPos = 0;
    ubyte curByte = 0;

    foreach (i; 0 .. nBits) {
        ubyte lvl = inBits[i] & 1u;
        ubyte rawBit = (lvl == prevLevel) ? 1 : 0;
        prevLevel = lvl;

        if (ones == 6) {
            if (rawBit == 1) {
                bitstuffErr = true;
                return outByteIdx;
            }
            // Discard stuffed zero
            ones = 0;
            stuffedCount++;
            continue;
        }

        if (rawBit == 1) ones++;
        else ones = 0;

        curByte |= cast(ubyte)(rawBit << outBitPos);
        outBitPos++;
        if (outBitPos == 8) {
            if (outByteIdx < maxBytes) {
                outBytes[outByteIdx++] = curByte;
            }
            curByte = 0;
            outBitPos = 0;
        }
    }
    return outByteIdx;
}
