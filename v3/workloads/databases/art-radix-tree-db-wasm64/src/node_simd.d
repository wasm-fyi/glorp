module node_simd;

import core.simd;
import ldc.simd;
import ldc.intrinsics;
import types;

@nogc nothrow pure:

pragma(LDC_intrinsic, "llvm.wasm.bitmask.v16i8")
private uint llvmWasmBitmask16(byte16 v);

/**
 * SIMD128 Node16 exact key lookup: compares all 16 sorted byte keys in parallel
 * via i8x16.eq + i8x16.bitmask and masks by valid slot count.
 * Returns slot index [0..count-1] or -1 if not found.
 */
pragma(inline, false)
int node16FindIndexSimd(const(ubyte)* keys, uint count, ubyte target) {
    if (count == 0) return -1;
    ubyte16 kvec = loadUnaligned!ubyte16(keys);
    ubyte16 tvec = cast(ubyte16) target;
    byte16 eqMask = equalMask!ubyte16(kvec, tvec);
    uint validMask = (count >= 16) ? 0xFFFFu : ((1u << count) - 1u);
    uint hits = llvmWasmBitmask16(eqMask) & validMask;
    if (hits == 0) return -1;
    return cast(int) llvm_cttz(hits, true);
}

/**
 * SIMD128 Node16 sorted insertion slot: counts how many active keys are
 * strictly smaller than `target` using unsigned i8x16.gt_u + bitmask + popcnt.
 */
pragma(inline, false)
uint node16LowerBoundSimd(const(ubyte)* keys, uint count, ubyte target) {
    if (count == 0) return 0;
    ubyte16 kvec = loadUnaligned!ubyte16(keys);
    ubyte16 tvec = cast(ubyte16) target;
    // tvec > kvec (unsigned) => keys[i] < target
    byte16 ltMask = greaterMask!ubyte16(tvec, kvec);
    uint validMask = (count >= 16) ? 0xFFFFu : ((1u << count) - 1u);
    uint hits = llvmWasmBitmask16(ltMask) & validMask;
    return cast(uint) llvm_ctpop(hits);
}

/**
 * SIMD128 prefix mismatch helper for 16-byte chunks: returns first differing byte
 * index in [0..len), or `len` if all match.
 */
pragma(inline, false)
uint simdComparePrefix16(const(ubyte)* a, const(ubyte)* b, uint len) {
    uint i = 0;
    if (len >= 16) {
        ubyte16 va = loadUnaligned!ubyte16(a);
        ubyte16 vb = loadUnaligned!ubyte16(b);
        byte16 neq = notEqualMask!ubyte16(va, vb);
        uint diff = llvmWasmBitmask16(neq);
        if (diff != 0) {
            return cast(uint) llvm_cttz(diff, true);
        }
        i = 16;
    }
    while (i < len) {
        if (a[i] != b[i]) return i;
        i++;
    }
    return len;
}
