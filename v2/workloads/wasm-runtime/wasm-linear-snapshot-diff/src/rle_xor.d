module rle_xor;

import core.simd;
import simd_diff;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);

// Format over 16-byte chunks:
//   tag in [0..127]   -> (tag + 1) zero chunks (unchanged 16-byte blocks)
//   tag in [128..255] -> (tag - 127) literal non-zero 16-byte XOR chunks following tag
size_t compressXorPageRle(const(ubyte)* xorPage, ubyte* outBuf, size_t maxOut) {
    size_t outPos = 0;
    size_t chunk = 0;

    while (chunk < CHUNKS_PER_PAGE) {
        if (isZeroChunk16(xorPage + chunk * 16)) {
            size_t run = 1;
            while (run < 128 && chunk + run < CHUNKS_PER_PAGE &&
                   isZeroChunk16(xorPage + (chunk + run) * 16)) {
                run++;
            }
            if (outPos + 1 > maxOut) return 0;
            outBuf[outPos++] = cast(ubyte)(run - 1);
            chunk += run;
        } else {
            size_t run = 1;
            while (run < 128 && chunk + run < CHUNKS_PER_PAGE &&
                   !isZeroChunk16(xorPage + (chunk + run) * 16)) {
                run++;
            }
            if (outPos + 1 + run * 16 > maxOut) return 0;
            outBuf[outPos++] = cast(ubyte)(0x80 | (run - 1));
            memcpy(outBuf + outPos, xorPage + chunk * 16, run * 16);
            outPos += run * 16;
            chunk += run;
        }
    }
    return outPos;
}

bool applyRleXorRollback(const(ubyte)* rleBuf, size_t rleLen, ubyte* pageDst) {
    size_t inPos = 0;
    size_t chunk = 0;

    while (inPos < rleLen && chunk < CHUNKS_PER_PAGE) {
        ubyte tag = rleBuf[inPos++];
        if ((tag & 0x80) == 0) {
            size_t run = cast(size_t)(tag) + 1;
            if (chunk + run > CHUNKS_PER_PAGE) return false;
            chunk += run;
        } else {
            size_t run = cast(size_t)(tag & 0x7F) + 1;
            if (chunk + run > CHUNKS_PER_PAGE) return false;
            if (inPos + run * 16 > rleLen) return false;
            for (size_t k = 0; k < run; k++) {
                size_t off = (chunk + k) * 16;
                ulong2 cur = loadU64x2(pageDst + off);
                ulong2 x = loadU64x2(rleBuf + inPos + k * 16);
                storeU64x2(pageDst + off, cur ^ x);
            }
            inPos += run * 16;
            chunk += run;
        }
    }
    return chunk == CHUNKS_PER_PAGE && inPos == rleLen;
}
