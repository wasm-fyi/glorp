module rlev2;

import orc_types;
import protobuf;

/// Official Apache ORC RLEv2 5-bit encoded bit-width table (32 entries)
immutable ubyte[32] CLOSEST_FIXED_BITS = [
    1,  2,  3,  4,  5,  6,  7,  8,
    9,  10, 11, 12, 13, 14, 15, 16,
    17, 18, 19, 20, 21, 22, 23, 24,
    26, 28, 30, 32, 40, 48, 56, 64
];

enum ubyte ENC_SHORT_REPEAT = 0; // 00
enum ubyte ENC_DIRECT       = 1; // 01
enum ubyte ENC_PATCHED_BASE = 2; // 10
enum ubyte ENC_DELTA        = 3; // 11

struct RleV2ModeCounts {
    ulong shortRepeat;
    ulong direct;
    ulong patchedBase;
    ulong delta;
}

@nogc nothrow {
    ubyte encodeBitWidth(uint bits) {
        if (bits == 0) return 0;
        for (ubyte i = 0; i < 32; i++) {
            if (CLOSEST_FIXED_BITS[i] >= bits) return i;
        }
        return 31;
    }

    uint findClosestBits(uint bits) {
        if (bits == 0) return 1;
        return CLOSEST_FIXED_BITS[encodeBitWidth(bits)];
    }

    uint bitsRequiredU64(ulong v) {
        if (v == 0) return 1;
        uint b = 0;
        while (v != 0) {
            v >>= 1;
            b++;
        }
        return b;
    }

    void writePackedBits(ref ByteBuf dst, const(ulong)* vals, size_t n, uint bitWidth) {
        ulong accum = 0;
        uint bitsInAccum = 0;
        ulong mask = bitWidth == 64 ? ulong.max : ((1UL << bitWidth) - 1UL);

        for (size_t i = 0; i < n; i++) {
            ulong v = vals[i] & mask;
            if (bitWidth == 64) {
                // Byte-aligned 64-bit big-endian
                for (int sh = 56; sh >= 0; sh -= 8) {
                    dst.putByte(cast(ubyte)((v >> sh) & 0xFF));
                }
            } else {
                // Big-endian bit stream (matching Apache ORC SerializationUtils.writeInts)
                int rem = cast(int) bitWidth;
                while (rem > 0) {
                    int space = 8 - cast(int) bitsInAccum;
                    if (rem >= space) {
                        int shift = rem - space;
                        ulong chunk = (v >> shift) & ((1UL << space) - 1UL);
                        accum = (accum << space) | chunk;
                        dst.putByte(cast(ubyte)(accum & 0xFF));
                        accum = 0;
                        bitsInAccum = 0;
                        rem -= space;
                    } else {
                        ulong chunk = v & ((1UL << rem) - 1UL);
                        accum = (accum << rem) | chunk;
                        bitsInAccum += cast(uint) rem;
                        rem = 0;
                    }
                }
            }
        }
        if (bitsInAccum > 0) {
            accum <<= (8 - bitsInAccum);
            dst.putByte(cast(ubyte)(accum & 0xFF));
        }
    }

    bool readPackedBits(const(ubyte)* src, size_t srcLen, ref size_t pos, ulong* dst, size_t n, uint bitWidth) {
        if (bitWidth == 64) {
            if (pos + n * 8 > srcLen) return false;
            for (size_t i = 0; i < n; i++) {
                ulong v = 0;
                for (int k = 0; k < 8; k++) {
                    v = (v << 8) | src[pos++];
                }
                dst[i] = v;
            }
            return true;
        }
        size_t totalBits = n * bitWidth;
        size_t totalBytes = (totalBits + 7) / 8;
        if (pos + totalBytes > srcLen) return false;

        ubyte curByte = 0;
        uint bitsLeft = 0;
        for (size_t i = 0; i < n; i++) {
            ulong v = 0;
            uint need = bitWidth;
            while (need > 0) {
                if (bitsLeft == 0) {
                    curByte = src[pos++];
                    bitsLeft = 8;
                }
                uint take = need < bitsLeft ? need : bitsLeft;
                uint shift = bitsLeft - take;
                ubyte chunk = cast(ubyte)((curByte >> shift) & ((1u << take) - 1u));
                v = (v << take) | chunk;
                bitsLeft -= take;
                need -= take;
            }
            dst[i] = v;
        }
        return true;
    }

    void writeUvarint(ref ByteBuf dst, ulong v) {
        while (v >= 0x80) {
            dst.putByte(cast(ubyte)((v & 0x7F) | 0x80));
            v >>= 7;
        }
        dst.putByte(cast(ubyte) v);
    }

    bool readUvarint(const(ubyte)* src, size_t len, ref size_t pos, out ulong v) {
        v = 0;
        uint shift = 0;
        while (pos < len && shift < 64) {
            ubyte b = src[pos++];
            v |= (cast(ulong)(b & 0x7F)) << shift;
            if ((b & 0x80) == 0) return true;
            shift += 7;
        }
        return false;
    }

    /// Encode signed or unsigned 64-bit integer array using Apache ORC RLEv2
    /// Actively selects SHORT_REPEAT, DELTA, PATCHED_BASE, or DIRECT per run!
    void rleV2Encode(
        const(long)* values,
        size_t count,
        bool isSigned,
        ref ByteBuf dst,
        ref RleV2ModeCounts stats
    ) {
        ulong[512] tmpBuf;
        ulong[512] patchVals;
        uint[512] patchIdx;

        size_t i = 0;
        while (i < count) {
            // 1. Check for SHORT_REPEAT (3..10 identical values)
            size_t repLen = 1;
            while (i + repLen < count && repLen < 10 && values[i + repLen] == values[i]) {
                repLen++;
            }
            if (repLen >= 3) {
                ulong encVal = isSigned ? zigzagEncode(values[i]) : cast(ulong) values[i];
                uint widthBytes = (bitsRequiredU64(encVal) + 7) / 8;
                if (widthBytes == 0) widthBytes = 1;
                ubyte hdr = cast(ubyte)((ENC_SHORT_REPEAT << 6) | ((widthBytes - 1) << 3) | (repLen - 3));
                dst.putByte(hdr);
                for (int b = cast(int) widthBytes - 1; b >= 0; b--) {
                    dst.putByte(cast(ubyte)((encVal >> (b * 8)) & 0xFF));
                }
                stats.shortRepeat++;
                i += repLen;
                continue;
            }

            // 2. Check for DELTA run (monotonic non-decreasing or non-increasing, len >= 4, max 256)
            size_t runMax = count - i;
            if (runMax > 256) runMax = 256;

            if (runMax >= 4) {
                long d0 = values[i + 1] - values[i];
                bool inc = d0 >= 0;
                size_t dLen = 2;
                bool allConstDelta = true;
                ulong maxDeltaMag = inc ? cast(ulong) d0 : cast(ulong)(-d0);

                while (dLen < runMax) {
                    long dd = values[i + dLen] - values[i + dLen - 1];
                    if ((inc && dd < 0) || (!inc && dd > 0)) break;
                    // Avoid overflow on extreme values
                    ulong mag = inc ? cast(ulong) dd : cast(ulong)(-dd);
                    if (mag > (1UL << 48)) break;
                    if (dd != d0) allConstDelta = false;
                    if (mag > maxDeltaMag) maxDeltaMag = mag;
                    dLen++;
                }

                if (dLen >= 4) {
                    uint dbw = allConstDelta ? 0 : findClosestBits(bitsRequiredU64(maxDeltaMag));
                    // In ORC RLEv2 DELTA, encBw == 0 is reserved for constant-delta runs;
                    // variable-delta runs must use at least 2-bit width (encBw >= 1).
                    if (!allConstDelta && dbw < 2) dbw = 2;
                    ubyte encBw = allConstDelta ? 0 : encodeBitWidth(dbw);
                    uint lenMinus1 = cast(uint)(dLen - 1);
                    dst.putByte(cast(ubyte)((ENC_DELTA << 6) | ((encBw & 0x1F) << 1) | ((lenMinus1 >> 8) & 1)));
                    dst.putByte(cast(ubyte)(lenMinus1 & 0xFF));

                    // Base value: zigzag if signed else unsigned varint
                    ulong baseEnc = isSigned ? zigzagEncode(values[i]) : cast(ulong) values[i];
                    writeUvarint(dst, baseEnc);
                    // Delta base (always zigzag signed)
                    writeUvarint(dst, zigzagEncode(d0));

                    if (!allConstDelta) {
                        for (size_t k = 2; k < dLen; k++) {
                            long dd = values[i + k] - values[i + k - 1];
                            tmpBuf[k - 2] = inc ? cast(ulong) dd : cast(ulong)(-dd);
                        }
                        writePackedBits(dst, tmpBuf.ptr, dLen - 2, dbw);
                    }
                    stats.delta++;
                    i += dLen;
                    continue;
                }
            }

            // 3. Collect up to 128 values for PATCHED_BASE vs DIRECT
            size_t litLen = runMax > 128 ? 128 : runMax;
            // Stop early if a 3+ short repeat or long monotonic delta starts ahead
            for (size_t k = 2; k + 3 <= litLen; k++) {
                if (values[i + k] == values[i + k + 1] && values[i + k] == values[i + k + 2]) {
                    litLen = k;
                    break;
                }
            }

            // Compute min/max & bit widths on raw values to check if PATCHED_BASE wins
            long minV = values[i];
            long maxV = values[i];
            for (size_t k = 0; k < litLen; k++) {
                if (values[i + k] < minV) minV = values[i + k];
                if (values[i + k] > maxV) maxV = values[i + k];
            }

            // Check if PATCHED_BASE saves bits (outliers present when litLen >= 16)
            ulong span = cast(ulong)(maxV - minV);
            uint fullSpanBits = findClosestBits(bitsRequiredU64(span));
            bool usedPatched = false;

            if (litLen >= 16 && fullSpanBits >= 12) {
                // Try reduced width = half of full span width (clamped to valid ORC widths)
                uint reducedBits = findClosestBits(fullSpanBits / 2);
                ulong reducedMask = (1UL << reducedBits) - 1UL;
                size_t pCount = 0;
                ulong maxPatchVal = 0;
                for (size_t k = 0; k < litLen; k++) {
                    ulong off = cast(ulong)(values[i + k] - minV);
                    if (off > reducedMask) {
                        patchIdx[pCount] = cast(uint) k;
                        ulong pv = off >> reducedBits;
                        patchVals[pCount] = pv;
                        if (pv > maxPatchVal) maxPatchVal = pv;
                        pCount++;
                    }
                }
                if (pCount > 0 && pCount <= litLen / 8 && pCount <= 63) {
                    // Emit PATCHED_BASE!
                    uint pw = findClosestBits(bitsRequiredU64(maxPatchVal));
                    uint pgw = 8; // gap fits in 8 bits since litLen <= 128
                    uint baseBytes = (bitsRequiredU64(minV < 0 ? cast(ulong)(-minV) : cast(ulong) minV) + 1 + 7) / 8;
                    if (baseBytes == 0) baseBytes = 1;
                    if (baseBytes > 8) baseBytes = 8;

                    ubyte encRed = encodeBitWidth(reducedBits);
                    uint lenM1 = cast(uint)(litLen - 1);
                    dst.putByte(cast(ubyte)((ENC_PATCHED_BASE << 6) | ((encRed & 0x1F) << 1) | ((lenM1 >> 8) & 1)));
                    dst.putByte(cast(ubyte)(lenM1 & 0xFF));
                    // Byte 3: [3b baseBytes-1][5b encoded patch width]
                    dst.putByte(cast(ubyte)(((baseBytes - 1) << 5) | (encodeBitWidth(pw) & 0x1F)));
                    // Byte 4: [3b pgw-1 (7 => 8 bits)][5b patch count (low 5) -> store count in byte 5 for simplicity]
                    dst.putByte(cast(ubyte) pCount);

                    // Signed big-endian base value (MSB is sign bit)
                    ulong absBase = minV < 0 ? cast(ulong)(-minV) : cast(ulong) minV;
                    ulong baseEnc = absBase;
                    if (minV < 0) {
                        baseEnc |= (1UL << (baseBytes * 8 - 1));
                    }
                    for (int b = cast(int) baseBytes - 1; b >= 0; b--) {
                        dst.putByte(cast(ubyte)((baseEnc >> (b * 8)) & 0xFF));
                    }

                    // Bit-packed low bits
                    for (size_t k = 0; k < litLen; k++) {
                        ulong off = cast(ulong)(values[i + k] - minV);
                        tmpBuf[k] = off & reducedMask;
                    }
                    writePackedBits(dst, tmpBuf.ptr, litLen, reducedBits);

                    // Patch list: (gap << pw) | patchVal packed into (pgw + pw) bits
                    uint prevIdx = 0;
                    for (size_t p = 0; p < pCount; p++) {
                        uint gap = patchIdx[p] - prevIdx;
                        prevIdx = patchIdx[p];
                        tmpBuf[p] = (cast(ulong) gap << pw) | patchVals[p];
                    }
                    writePackedBits(dst, tmpBuf.ptr, pCount, pgw + pw);

                    stats.patchedBase++;
                    i += litLen;
                    usedPatched = true;
                }
            }

            if (!usedPatched) {
                // Emit DIRECT
                ulong maxEnc = 0;
                for (size_t k = 0; k < litLen; k++) {
                    ulong ev = isSigned ? zigzagEncode(values[i + k]) : cast(ulong) values[i + k];
                    tmpBuf[k] = ev;
                    if (ev > maxEnc) maxEnc = ev;
                }
                uint bw = findClosestBits(bitsRequiredU64(maxEnc));
                ubyte encBw = encodeBitWidth(bw);
                uint lenM1 = cast(uint)(litLen - 1);
                dst.putByte(cast(ubyte)((ENC_DIRECT << 6) | ((encBw & 0x1F) << 1) | ((lenM1 >> 8) & 1)));
                dst.putByte(cast(ubyte)(lenM1 & 0xFF));
                writePackedBits(dst, tmpBuf.ptr, litLen, bw);
                stats.direct++;
                i += litLen;
            }
        }
    }

    /// Decode an Apache ORC RLEv2 stream back to exact 64-bit integers
    bool rleV2Decode(
        const(ubyte)* src,
        size_t srcLen,
        bool isSigned,
        long* dst,
        size_t expectedCount
    ) {
        ulong[512] tmpBuf;
        size_t pos = 0;
        size_t outIdx = 0;

        while (outIdx < expectedCount) {
            if (pos >= srcLen) return false;
            ubyte h0 = src[pos++];
            ubyte enc = h0 >> 6;

            if (enc == ENC_SHORT_REPEAT) {
                uint widthBytes = ((h0 >> 3) & 0x07) + 1;
                uint repCount = (h0 & 0x07) + 3;
                if (pos + widthBytes > srcLen || outIdx + repCount > expectedCount) return false;
                ulong raw = 0;
                for (uint b = 0; b < widthBytes; b++) {
                    raw = (raw << 8) | src[pos++];
                }
                long val = isSigned ? zigzagDecode(raw) : cast(long) raw;
                for (uint r = 0; r < repCount; r++) {
                    dst[outIdx++] = val;
                }
            } else if (enc == ENC_DIRECT) {
                if (pos >= srcLen) return false;
                ubyte h1 = src[pos++];
                uint bw = CLOSEST_FIXED_BITS[(h0 >> 1) & 0x1F];
                size_t runLen = (cast(size_t)(h0 & 1) << 8) | h1;
                runLen += 1;
                if (outIdx + runLen > expectedCount) return false;
                if (!readPackedBits(src, srcLen, pos, tmpBuf.ptr, runLen, bw)) return false;
                for (size_t k = 0; k < runLen; k++) {
                    dst[outIdx++] = isSigned ? zigzagDecode(tmpBuf[k]) : cast(long) tmpBuf[k];
                }
            } else if (enc == ENC_DELTA) {
                if (pos >= srcLen) return false;
                ubyte h1 = src[pos++];
                ubyte encBw = (h0 >> 1) & 0x1F;
                size_t runLen = ((cast(size_t)(h0 & 1) << 8) | h1) + 1;
                if (outIdx + runLen > expectedCount) return false;

                ulong baseRaw, dbRaw;
                if (!readUvarint(src, srcLen, pos, baseRaw)) return false;
                if (!readUvarint(src, srcLen, pos, dbRaw)) return false;
                long baseVal = isSigned ? zigzagDecode(baseRaw) : cast(long) baseRaw;
                long deltaBase = zigzagDecode(dbRaw);

                dst[outIdx++] = baseVal;
                if (runLen >= 2) {
                    dst[outIdx++] = baseVal + deltaBase;
                }
                if (encBw == 0) {
                    long cur = baseVal + deltaBase;
                    for (size_t k = 2; k < runLen; k++) {
                        cur += deltaBase;
                        dst[outIdx++] = cur;
                    }
                } else {
                    uint dbw = CLOSEST_FIXED_BITS[encBw];
                    if (!readPackedBits(src, srcLen, pos, tmpBuf.ptr, runLen - 2, dbw)) return false;
                    long cur = baseVal + deltaBase;
                    bool inc = deltaBase >= 0;
                    for (size_t k = 2; k < runLen; k++) {
                        long mag = cast(long) tmpBuf[k - 2];
                        cur = inc ? (cur + mag) : (cur - mag);
                        dst[outIdx++] = cur;
                    }
                }
            } else if (enc == ENC_PATCHED_BASE) {
                if (pos + 3 > srcLen) return false;
                ubyte h1 = src[pos++];
                ubyte h2 = src[pos++];
                ubyte pCount = src[pos++];

                uint redBits = CLOSEST_FIXED_BITS[(h0 >> 1) & 0x1F];
                size_t runLen = ((cast(size_t)(h0 & 1) << 8) | h1) + 1;
                uint baseBytes = ((h2 >> 5) & 0x07) + 1;
                uint pw = CLOSEST_FIXED_BITS[h2 & 0x1F];
                if (pos + baseBytes > srcLen || outIdx + runLen > expectedCount) return false;

                ulong baseRaw = 0;
                for (uint b = 0; b < baseBytes; b++) {
                    baseRaw = (baseRaw << 8) | src[pos++];
                }
                ulong signBit = 1UL << (baseBytes * 8 - 1);
                long baseVal;
                if ((baseRaw & signBit) != 0) {
                    baseVal = -cast(long)(baseRaw & ~signBit);
                } else {
                    baseVal = cast(long) baseRaw;
                }

                if (!readPackedBits(src, srcLen, pos, tmpBuf.ptr, runLen, redBits)) return false;
                for (size_t k = 0; k < runLen; k++) {
                    dst[outIdx + k] = baseVal + cast(long) tmpBuf[k];
                }

                if (pCount > 0) {
                    if (!readPackedBits(src, srcLen, pos, tmpBuf.ptr, pCount, 8 + pw)) return false;
                    ulong pMask = (1UL << pw) - 1UL;
                    size_t curIdx = 0;
                    for (size_t p = 0; p < pCount; p++) {
                        ulong entry = tmpBuf[p];
                        uint gap = cast(uint)(entry >> pw);
                        ulong pval = entry & pMask;
                        curIdx += gap;
                        if (curIdx >= runLen) return false;
                        dst[outIdx + curIdx] += cast(long)(pval << redBits);
                    }
                }
                outIdx += runLen;
            }
        }
        return outIdx == expectedCount;
    }

    /// Apache ORC Byte RLE encoder (used for PRESENT null bitmaps and BOOLEAN streams)
    void byteRleEncode(const(ubyte)* data, size_t n, ref ByteBuf dst) {
        size_t i = 0;
        while (i < n) {
            size_t run = 1;
            while (i + run < n && run < 130 && data[i + run] == data[i]) {
                run++;
            }
            if (run >= 3) {
                dst.putByte(cast(ubyte)(run - 3)); // 0..127 => repeat (hdr+3)
                dst.putByte(data[i]);
                i += run;
            } else {
                size_t start = i;
                size_t lit = 0;
                while (i < n && lit < 128) {
                    if (i + 2 < n && data[i] == data[i + 1] && data[i] == data[i + 2]) break;
                    i++;
                    lit++;
                }
                dst.putByte(cast(ubyte)(cast(byte)(-cast(int) lit))); // -1..-128 => literal run
                dst.putBytes(data + start, lit);
            }
        }
    }

    bool byteRleDecode(const(ubyte)* src, size_t srcLen, ubyte* dst, size_t expectedBytes) {
        size_t pos = 0;
        size_t outIdx = 0;
        while (outIdx < expectedBytes) {
            if (pos >= srcLen) return false;
            byte hdr = cast(byte) src[pos++];
            if (hdr >= 0) {
                if (pos >= srcLen) return false;
                ubyte val = src[pos++];
                size_t cnt = cast(size_t) hdr + 3;
                if (outIdx + cnt > expectedBytes) return false;
                memset(dst + outIdx, val, cnt);
                outIdx += cnt;
            } else {
                size_t cnt = cast(size_t)(-cast(int) hdr);
                if (pos + cnt > srcLen || outIdx + cnt > expectedBytes) return false;
                memcpy(dst + outIdx, src + pos, cnt);
                pos += cnt;
                outIdx += cnt;
            }
        }
        return outIdx == expectedBytes;
    }
}
