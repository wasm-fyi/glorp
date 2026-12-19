module crockford;

import core.simd;
import ldc.simd;
import ldc.intrinsics;

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.wasm.bitmask.v16i8")
private uint llvmWasmBitmask16(byte16 v);

static immutable string CROCKFORD_ENCODE = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
static immutable string CROCKFORD_CHECK  = "0123456789ABCDEFGHJKMNPQRSTVWXYZ*~$=U";

private byte decodeCrockfordChar(ubyte c, bool allowCheck) {
    if (c >= '0' && c <= '9') return cast(byte)(c - '0');
    if (c >= 'a' && c <= 'z') c = cast(ubyte)(c - ('a' - 'A'));
    switch (c) {
        case 'O': return 0;
        case 'I': case 'L': return 1;
        case 'A': return 10;
        case 'B': return 11;
        case 'C': return 12;
        case 'D': return 13;
        case 'E': return 14;
        case 'F': return 15;
        case 'G': return 16;
        case 'H': return 17;
        case 'J': return 18;
        case 'K': return 19;
        case 'M': return 20;
        case 'N': return 21;
        case 'P': return 22;
        case 'Q': return 23;
        case 'R': return 24;
        case 'S': return 25;
        case 'T': return 26;
        case 'V': return 27;
        case 'W': return 28;
        case 'X': return 29;
        case 'Y': return 30;
        case 'Z': return 31;
        default: break;
    }
    if (allowCheck) {
        if (c == '*') return 32;
        if (c == '~') return 33;
        if (c == '$') return 34;
        if (c == '=') return 35;
        if (c == 'U') return 36;
    }
    return -1;
}

/**
 * SIMD128 fast ASCII check: verifies 16 bytes at a time are printable ASCII [0x21..0x7E]
 * with no whitespace or control chars before scalar normalization.
 */
pragma(inline, false)
bool simdCheckPrintableAscii(const(ubyte)* s, uint len) {
    const ubyte16 loBound = cast(ubyte16) 0x20;
    const ubyte16 hiBound = cast(ubyte16) 0x7E;
    uint i = 0;
    while (i + 16 <= len) {
        ubyte16 v = loadUnaligned!ubyte16(s + i);
        // Valid if v > 0x20 && v <= 0x7E
        byte16 gtLo = greaterMask!ubyte16(v, loBound);
        byte16 gtHi = greaterMask!ubyte16(v, hiBound);
        uint mLo = llvmWasmBitmask16(gtLo);
        uint mHi = llvmWasmBitmask16(gtHi);
        if (mLo != 0xFFFFu || mHi != 0) return false;
        i += 16;
    }
    while (i < len) {
        if (s[i] <= 0x20 || s[i] > 0x7E) return false;
        i++;
    }
    return true;
}

struct CrockfordResult {
    uint outLen;
    uint mod37;
}

/**
 * Encodes arbitrary bytes into Crockford Base32 (MSB-first 5-bit stream),
 * optionally inserting '-' every `groupSize` chars and appending mod-37 check char.
 * Returns {outLen, mod37} as Wasm2 multi-value struct.
 */
pragma(inline, false)
CrockfordResult crockfordEncode(
    const(ubyte)* src,
    uint srcLen,
    ubyte* dst,
    uint dstCap,
    uint groupSize,
    bool withCheck
) {
    uint bitBuf = 0;
    uint bitCnt = 0;
    uint outLen = 0;
    uint rawChars = 0;
    uint mod37 = 0;

    for (uint i = 0; i < srcLen; i++) {
        ubyte b = src[i];
        mod37 = ((mod37 << 8) + b) % 37u;
        bitBuf = (bitBuf << 8) | b;
        bitCnt += 8;
        while (bitCnt >= 5) {
            bitCnt -= 5;
            uint sym = (bitBuf >> bitCnt) & 0x1Fu;
            if (groupSize > 0 && rawChars > 0 && (rawChars % groupSize) == 0 && outLen < dstCap) {
                dst[outLen++] = '-';
            }
            if (outLen < dstCap) {
                dst[outLen++] = cast(ubyte) CROCKFORD_ENCODE[sym];
            }
            rawChars++;
        }
    }
    if (bitCnt > 0) {
        uint sym = (bitBuf << (5 - bitCnt)) & 0x1Fu;
        if (groupSize > 0 && rawChars > 0 && (rawChars % groupSize) == 0 && outLen < dstCap) {
            dst[outLen++] = '-';
        }
        if (outLen < dstCap) {
            dst[outLen++] = cast(ubyte) CROCKFORD_ENCODE[sym];
        }
    }
    if (withCheck && outLen < dstCap) {
        dst[outLen++] = cast(ubyte) CROCKFORD_CHECK[mod37];
    }
    return CrockfordResult(outLen, mod37);
}

/**
 * Decodes Crockford Base32 string (ignoring '-', normalizing I/L->1, O->0),
 * verifying optional trailing mod-37 check symbol.
 */
pragma(inline, false)
CrockfordResult crockfordDecode(
    const(ubyte)* src,
    uint srcLen,
    ubyte* dst,
    uint dstCap,
    bool hasCheck
) {
    if (!simdCheckPrintableAscii(src, srcLen)) {
        return CrockfordResult(0, 0xFFFFu);
    }

    uint bitBuf = 0;
    uint bitCnt = 0;
    uint outLen = 0;
    uint mod37 = 0;

    uint limit = srcLen;
    byte expectedCheck = -1;
    if (hasCheck) {
        if (srcLen == 0) return CrockfordResult(0, 0xFFFFu);
        expectedCheck = decodeCrockfordChar(src[srcLen - 1], true);
        if (expectedCheck < 0) return CrockfordResult(0, 0xFFFFu);
        limit = srcLen - 1;
    }

    for (uint i = 0; i < limit; i++) {
        ubyte c = src[i];
        if (c == '-') continue;
        byte v = decodeCrockfordChar(c, false);
        if (v < 0) return CrockfordResult(0, 0xFFFFu);
        bitBuf = (bitBuf << 5) | cast(uint) v;
        bitCnt += 5;
        if (bitCnt >= 8) {
            bitCnt -= 8;
            ubyte b = cast(ubyte)((bitBuf >> bitCnt) & 0xFFu);
            if (outLen < dstCap) {
                dst[outLen++] = b;
            }
            mod37 = ((mod37 << 8) + b) % 37u;
        }
    }

    if (hasCheck && cast(uint) expectedCheck != mod37) {
        return CrockfordResult(0, 0xFFFFu);
    }
    return CrockfordResult(outLen, mod37);
}

/**
 * Encodes a 128-bit ULID (48-bit timestamp + 80-bit randomness) into canonical 26-char Crockford Base32.
 */
void encodeUlid(ulong ts48, ulong randHi16, ulong randLo64, ubyte* out26) {
    // 10 chars for 48-bit ms timestamp (2 leading zero bits + 48 = 50 bits)
    for (int i = 9; i >= 0; i--) {
        out26[i] = cast(ubyte) CROCKFORD_ENCODE[cast(uint)(ts48 & 0x1FUL)];
        ts48 >>= 5;
    }
    // 16 chars for 80-bit randomness
    ulong lo = randLo64;
    for (int i = 25; i >= 14; i--) {
        out26[i] = cast(ubyte) CROCKFORD_ENCODE[cast(uint)(lo & 0x1FUL)];
        lo >>= 5;
    }
    // Remaining 4 bits of randLo64 + 16 bits of randHi16 = 20 bits (4 chars)
    uint top20 = cast(uint)((randHi16 << 4) | (lo & 0xFUL));
    for (int i = 13; i >= 10; i--) {
        out26[i] = cast(ubyte) CROCKFORD_ENCODE[top20 & 0x1Fu];
        top20 >>= 5;
    }
}
