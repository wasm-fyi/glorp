module packbits;

@nogc nothrow pure:

private int flushLiteral(const(ubyte)* litBuf, size_t litLen, ubyte* output, ref size_t outPos, size_t outCap) {
    if (litLen == 0) return 0;
    if (litLen > 128 || outPos + 1 + litLen > outCap) return -1;
    output[outPos++] = cast(ubyte)(cast(byte)(litLen - 1));
    for (size_t i = 0; i < litLen; ++i) {
        output[outPos++] = litBuf[i];
    }
    return 0;
}

int packbitsEncode(const(ubyte)* input, size_t inLen, ubyte* output, size_t outCap, out size_t outLen) {
    outLen = 0;
    if (inLen == 0) return 0;

    ubyte[128] litBuf = void;
    size_t litLen = 0;
    size_t outPos = 0;
    size_t pos = 0;

    while (pos < inLen) {
        ubyte cur = input[pos];
        size_t runLen = 1;
        while (pos + runLen < inLen && runLen < 128 && input[pos + runLen] == cur) {
            ++runLen;
        }

        // Apple/TIFF PackBits lookahead: emit replicate run if >= 3 bytes,
        // or if >= 2 bytes when literal buffer is empty or would overflow 128.
        if (runLen >= 3 || (runLen == 2 && (litLen == 0 || litLen + 2 > 128))) {
            if (flushLiteral(litBuf.ptr, litLen, output, outPos, outCap) < 0) return -1;
            litLen = 0;

            if (outPos + 2 > outCap) return -2;
            byte ctrl = cast(byte)(1 - cast(int)runLen);
            output[outPos++] = cast(ubyte)ctrl;
            output[outPos++] = cur;
            pos += runLen;
        } else {
            size_t take = runLen; // 1 or 2
            if (litLen + take > 128) {
                if (flushLiteral(litBuf.ptr, litLen, output, outPos, outCap) < 0) return -1;
                litLen = 0;
            }
            for (size_t k = 0; k < take; ++k) {
                litBuf[litLen++] = cur;
            }
            pos += take;

            if (litLen == 128) {
                if (flushLiteral(litBuf.ptr, litLen, output, outPos, outCap) < 0) return -1;
                litLen = 0;
            }
        }
    }

    if (flushLiteral(litBuf.ptr, litLen, output, outPos, outCap) < 0) return -1;
    outLen = outPos;
    return 0;
}

int packbitsDecode(const(ubyte)* input, size_t inLen, ubyte* output, size_t outCap, out size_t outLen) {
    outLen = 0;
    size_t inPos = 0;
    size_t outPos = 0;

    while (inPos < inLen) {
        byte ctrl = cast(byte)input[inPos++];
        if (ctrl == -128) {
            // TIFF 6.0 spec: -128 (0x80) is a no-op
            continue;
        } else if (ctrl >= 0) {
            size_t count = cast(size_t)(cast(int)ctrl + 1);
            if (inPos + count > inLen) return -1;
            if (outPos + count > outCap) return -2;
            for (size_t i = 0; i < count; ++i) {
                output[outPos++] = input[inPos++];
            }
        } else {
            size_t count = cast(size_t)(1 - cast(int)ctrl);
            if (inPos >= inLen) return -3;
            if (outPos + count > outCap) return -4;
            ubyte val = input[inPos++];
            for (size_t i = 0; i < count; ++i) {
                output[outPos++] = val;
            }
        }
    }

    outLen = outPos;
    return 0;
}
