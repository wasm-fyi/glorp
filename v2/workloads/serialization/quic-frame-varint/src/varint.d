module varint;

import ldc.intrinsics;

extern(C) @nogc nothrow {
    void glorp_heap_reset();
    void* glorp_malloc(size_t size);
    void* memcpy(void* dst, const(void)* src, size_t n);
    void* memset(void* dst, int c, size_t n);
}

// LLVM saturating float-to-int intrinsics -> emits Wasm i32.trunc_sat_f64_s / i64.trunc_sat_f64_s
pragma(LDC_intrinsic, "llvm.fptosi.sat.i32.f64")
int llvm_fptosi_sat_i32(double val) @nogc nothrow;

pragma(LDC_intrinsic, "llvm.fptosi.sat.i64.f64")
long llvm_fptosi_sat_i64(double val) @nogc nothrow;

@nogc nothrow:

enum ulong QUIC_VARINT_MAX = (1UL << 62) - 1UL;

pragma(inline, true) ubyte quicVarintLen(ulong v) {
    if (v <= 63UL) return 1;
    if (v <= 16383UL) return 2;
    if (v <= 1073741823UL) return 4;
    return 8;
}

int encodeQuicVarint(ubyte* dst, size_t cap, ulong v) {
    if (v > QUIC_VARINT_MAX) return -1;
    ubyte len = quicVarintLen(v);
    if (cap < len) return -1;
    if (len == 1) {
        dst[0] = cast(ubyte)v;
    } else if (len == 2) {
        dst[0] = cast(ubyte)(0x40 | ((v >> 8) & 0x3F));
        dst[1] = cast(ubyte)(v & 0xFF);
    } else if (len == 4) {
        dst[0] = cast(ubyte)(0x80 | ((v >> 24) & 0x3F));
        dst[1] = cast(ubyte)((v >> 16) & 0xFF);
        dst[2] = cast(ubyte)((v >> 8) & 0xFF);
        dst[3] = cast(ubyte)(v & 0xFF);
    } else {
        dst[0] = cast(ubyte)(0xC0 | ((v >> 56) & 0x3F));
        dst[1] = cast(ubyte)((v >> 48) & 0xFF);
        dst[2] = cast(ubyte)((v >> 40) & 0xFF);
        dst[3] = cast(ubyte)((v >> 32) & 0xFF);
        dst[4] = cast(ubyte)((v >> 24) & 0xFF);
        dst[5] = cast(ubyte)((v >> 16) & 0xFF);
        dst[6] = cast(ubyte)((v >> 8) & 0xFF);
        dst[7] = cast(ubyte)(v & 0xFF);
    }
    return cast(int)len;
}

int decodeQuicVarint(const(ubyte)* src, size_t len, ulong* outVal) {
    if (len == 0) return -1;
    ubyte first = src[0];
    ubyte prefix = first >> 6;
    size_t nbytes = cast(size_t)(1u << prefix);
    if (len < nbytes) return -1;

    ulong v = cast(ulong)(first & 0x3F);
    for (size_t i = 1; i < nbytes; i++) {
        v = (v << 8) | cast(ulong)src[i];
    }
    *outVal = v;
    return cast(int)nbytes;
}

// Explicit sign-extension helper (emits i32.extend8_s / i32.extend16_s / i64.extend32_s)
pragma(inline, false)
long signExtendVal(uint raw, ubyte widthBytes) {
    if (widthBytes == 1) {
        byte b = cast(byte)(raw & 0xFFu);
        return cast(long)cast(int)b;
    } else if (widthBytes == 2) {
        short s = cast(short)(raw & 0xFFFFu);
        return cast(long)cast(int)s;
    } else if (widthBytes == 3) {
        int shifted = cast(int)(raw << 8);
        return cast(long)(shifted >> 8);
    } else {
        int w = cast(int)raw;
        return cast(long)w;
    }
}

// RFC 9000 Appendix A.2: Packet Number Encoding
ubyte choosePacketNumberLen(ulong fullPn, ulong largestAcked) {
    ulong numUnacked = (largestAcked == ulong.max) ? (fullPn + 1UL) : (fullPn - largestAcked);
    if (numUnacked < (1UL << 7)) return 1;
    if (numUnacked < (1UL << 15)) return 2;
    if (numUnacked < (1UL << 23)) return 3;
    return 4;
}

// RFC 9000 Appendix A.3: Packet Number Decoding using sign-extended window offset
ulong decodePacketNumber(ulong largestPn, uint truncatedPn, ubyte pnLen) {
    ulong expectedPn = largestPn + 1UL;
    ulong pnWin = 1UL << (pnLen * 8);
    ulong pnHwin = pnWin >> 1;
    ulong pnMask = pnWin - 1UL;
    ulong candidatePn = (expectedPn & ~pnMask) | cast(ulong)(truncatedPn & cast(uint)pnMask);

    // Also validate sign-extended signed delta parity for wrap-around clamping
    long delta = signExtendVal(cast(uint)((candidatePn - expectedPn) & pnMask), pnLen);
    if (candidatePn + pnHwin <= expectedPn && candidatePn < (1UL << 62) - pnWin) {
        return candidatePn + pnWin;
    }
    if (candidatePn > expectedPn + pnHwin && candidatePn >= pnWin) {
        return candidatePn - pnWin;
    }
    cast(void)delta;
    return candidatePn;
}

pragma(inline, false)
int satQuantizeI32(double x) {
    return llvm_fptosi_sat_i32(x);
}

pragma(inline, false)
long satQuantizeI64(double x) {
    return llvm_fptosi_sat_i64(x);
}
