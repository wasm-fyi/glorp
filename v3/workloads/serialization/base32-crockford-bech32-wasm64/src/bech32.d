module bech32;

import core.simd;
import ldc.simd;
import ldc.intrinsics;

@nogc nothrow:

pragma(LDC_intrinsic, "llvm.wasm.bitmask.v16i8")
private uint llvmWasmBitmask16(byte16 v);

enum uint BECH32_CONST = 1u;
enum uint BECH32M_CONST = 0x2bc830a3u;

enum uint ENC_INVALID = 0u;
enum uint ENC_BECH32  = 1u;
enum uint ENC_BECH32M = 2u;

static immutable string BECH32_CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l";

private immutable byte[128] BECH32_REV = [
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
    15,-1,10,17,21,20,26,30, 7, 5,-1,-1,-1,-1,-1,-1,
    -1,29,-1,24,13,25, 9, 8,23,-1,18,22,31,27,19,-1,
     1, 0, 3,16,11,28,12,14, 6, 4, 2,-1,-1,-1,-1,-1,
    -1,29,-1,24,13,25, 9, 8,23,-1,18,22,31,27,19,-1,
     1, 0, 3,16,11,28,12,14, 6, 4, 2,-1,-1,-1,-1,-1
];

uint bech32PolymodStep(uint pre, ubyte v) {
    uint b = pre >> 25;
    uint c = ((pre & 0x1ffffffu) << 5) ^ v;
    if ((b & 1u) != 0)  c ^= 0x3b6a57b2u;
    if ((b & 2u) != 0)  c ^= 0x26508e6du;
    if ((b & 4u) != 0)  c ^= 0x1ea119fau;
    if ((b & 8u) != 0)  c ^= 0x3d4233ddu;
    if ((b & 16u) != 0) c ^= 0x2a1462b3u;
    return c;
}

uint bech32HrpExpandPolymod(const(ubyte)* hrp, uint hrpLen) {
    uint c = 1u;
    for (uint i = 0; i < hrpLen; i++) {
        c = bech32PolymodStep(c, cast(ubyte)(hrp[i] >> 5));
    }
    c = bech32PolymodStep(c, 0);
    for (uint i = 0; i < hrpLen; i++) {
        c = bech32PolymodStep(c, cast(ubyte)(hrp[i] & 0x1Fu));
    }
    return c;
}

/**
 * SIMD128 case-uniformity & printable-range scan:
 * Returns bit 0 = hasLower, bit 1 = hasUpper, bit 2 = invalidChar.
 */
pragma(inline, false)
uint simdScanBech32Case(const(ubyte)* s, uint len) {
    const ubyte16 loA = cast(ubyte16) ('A' - 1);
    const ubyte16 hiZ = cast(ubyte16) 'Z';
    const ubyte16 loa = cast(ubyte16) ('a' - 1);
    const ubyte16 hiz = cast(ubyte16) 'z';
    const ubyte16 loPrint = cast(ubyte16) 32;
    const ubyte16 hiPrint = cast(ubyte16) 126;

    uint hasUpper = 0;
    uint hasLower = 0;
    uint invalid = 0;

    uint i = 0;
    while (i + 16 <= len) {
        ubyte16 v = loadUnaligned!ubyte16(s + i);
        uint mUpper = llvmWasmBitmask16(greaterMask!ubyte16(v, loA)) &
                      (llvmWasmBitmask16(greaterMask!ubyte16(v, hiZ)) ^ 0xFFFFu);
        uint mLower = llvmWasmBitmask16(greaterMask!ubyte16(v, loa)) &
                      (llvmWasmBitmask16(greaterMask!ubyte16(v, hiz)) ^ 0xFFFFu);
        uint mBad = (llvmWasmBitmask16(greaterMask!ubyte16(v, loPrint)) ^ 0xFFFFu) |
                     llvmWasmBitmask16(greaterMask!ubyte16(v, hiPrint));
        if (mUpper != 0) hasUpper = 1;
        if (mLower != 0) hasLower = 1;
        if (mBad != 0) invalid = 1;
        i += 16;
    }
    while (i < len) {
        ubyte c = s[i];
        if (c < 33 || c > 126) invalid = 1;
        if (c >= 'A' && c <= 'Z') hasUpper = 1;
        if (c >= 'a' && c <= 'z') hasLower = 1;
        i++;
    }
    return hasLower | (hasUpper << 1) | (invalid << 2);
}

struct SegWitResult {
    uint encoding;
    uint witVer;
    uint progLen;
}

private bool convertBits(
    const(ubyte)* inp,
    uint inLen,
    uint fromBits,
    uint toBits,
    bool pad,
    ubyte* outp,
    uint* outLen
) {
    uint acc = 0;
    uint bits = 0;
    uint maxv = (1u << toBits) - 1u;
    uint maxAcc = (1u << (fromBits + toBits - 1u)) - 1u;
    uint pos = 0;

    for (uint i = 0; i < inLen; i++) {
        uint val = inp[i];
        if ((val >> fromBits) != 0) return false;
        acc = ((acc << fromBits) | val) & maxAcc;
        bits += fromBits;
        while (bits >= toBits) {
            bits -= toBits;
            outp[pos++] = cast(ubyte)((acc >> bits) & maxv);
        }
    }
    if (pad) {
        if (bits > 0) {
            outp[pos++] = cast(ubyte)((acc << (toBits - bits)) & maxv);
        }
    } else if (bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0) {
        return false;
    }
    *outLen = pos;
    return true;
}

/**
 * Decodes and validates a BIP-173 / BIP-350 SegWit Bech32/Bech32m address.
 * Returns {encoding, witVer, progLen} via Wasm2 multi-value return.
 */
pragma(inline, false)
SegWitResult decodeSegWitAddress(
    const(ubyte)* addr,
    uint addrLen,
    const(ubyte)* expectedHrp,
    uint expectedHrpLen,
    ubyte* outProg
) {
    if (addrLen < 8 || addrLen > 90) return SegWitResult(ENC_INVALID, 0, 0);

    uint caseFlags = simdScanBech32Case(addr, addrLen);
    if ((caseFlags & 4u) != 0 || (caseFlags & 3u) == 3u) {
        return SegWitResult(ENC_INVALID, 0, 0);
    }

    int sep = -1;
    for (int i = cast(int) addrLen - 1; i >= 0; i--) {
        if (addr[i] == '1') {
            sep = i;
            break;
        }
    }
    if (sep < 1 || sep + 7 > cast(int) addrLen) {
        return SegWitResult(ENC_INVALID, 0, 0);
    }

    uint hrpLen = cast(uint) sep;
    if (hrpLen != expectedHrpLen) return SegWitResult(ENC_INVALID, 0, 0);

    ubyte[16] hrpBuf;
    for (uint i = 0; i < hrpLen; i++) {
        ubyte c = addr[i];
        if (c >= 'A' && c <= 'Z') c = cast(ubyte)(c + ('a' - 'A'));
        if (c != expectedHrp[i]) return SegWitResult(ENC_INVALID, 0, 0);
        hrpBuf[i] = c;
    }

    uint chk = bech32HrpExpandPolymod(&hrpBuf[0], hrpLen);
    ubyte[80] data5;
    uint dataLen = 0;
    for (uint i = hrpLen + 1; i < addrLen; i++) {
        ubyte ch = addr[i];
        byte v = (ch < 128) ? BECH32_REV[ch] : -1;
        if (v < 0) return SegWitResult(ENC_INVALID, 0, 0);
        chk = bech32PolymodStep(chk, cast(ubyte) v);
        if (i + 6 < addrLen) {
            data5[dataLen++] = cast(ubyte) v;
        }
    }

    uint enc = ENC_INVALID;
    if (chk == BECH32_CONST) enc = ENC_BECH32;
    else if (chk == BECH32M_CONST) enc = ENC_BECH32M;
    else return SegWitResult(ENC_INVALID, 0, 0);

    if (dataLen == 0) return SegWitResult(ENC_INVALID, 0, 0);
    uint witVer = data5[0];
    if (witVer > 16) return SegWitResult(ENC_INVALID, 0, 0);
    if (witVer == 0 && enc != ENC_BECH32) return SegWitResult(ENC_INVALID, 0, 0);
    if (witVer != 0 && enc != ENC_BECH32M) return SegWitResult(ENC_INVALID, 0, 0);

    uint progLen = 0;
    if (!convertBits(&data5[1], dataLen - 1, 5, 8, false, outProg, &progLen)) {
        return SegWitResult(ENC_INVALID, 0, 0);
    }
    if (progLen < 2 || progLen > 40) return SegWitResult(ENC_INVALID, 0, 0);
    if (witVer == 0 && progLen != 20 && progLen != 32) return SegWitResult(ENC_INVALID, 0, 0);

    return SegWitResult(enc, witVer, progLen);
}

/**
 * Encodes a SegWit witness version + program into Bech32 (v0) or Bech32m (v1..v16).
 */
uint encodeSegWitAddress(
    const(ubyte)* hrp,
    uint hrpLen,
    uint witVer,
    const(ubyte)* prog,
    uint progLen,
    ubyte* outAddr
) {
    ubyte[72] data5;
    data5[0] = cast(ubyte) witVer;
    uint dlen = 0;
    if (!convertBits(prog, progLen, 8, 5, true, &data5[1], &dlen)) return 0;
    uint total5 = dlen + 1;

    uint pos = 0;
    for (uint i = 0; i < hrpLen; i++) outAddr[pos++] = hrp[i];
    outAddr[pos++] = '1';

    uint chk = bech32HrpExpandPolymod(hrp, hrpLen);
    for (uint i = 0; i < total5; i++) {
        chk = bech32PolymodStep(chk, data5[i]);
        outAddr[pos++] = cast(ubyte) BECH32_CHARSET[data5[i]];
    }
    for (uint i = 0; i < 6; i++) {
        chk = bech32PolymodStep(chk, 0);
    }
    uint targetConst = (witVer == 0) ? BECH32_CONST : BECH32M_CONST;
    chk ^= targetConst;
    for (uint i = 0; i < 6; i++) {
        uint val = (chk >> (5u * (5u - i))) & 0x1Fu;
        outAddr[pos++] = cast(ubyte) BECH32_CHARSET[val];
    }
    return pos;
}
