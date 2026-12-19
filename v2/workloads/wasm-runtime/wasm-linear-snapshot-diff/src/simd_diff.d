module simd_diff;

import core.simd;
import ldc.simd;

@nogc nothrow:

enum size_t WASM_PAGE_BYTES = 65536;
enum size_t CHUNKS_PER_PAGE = WASM_PAGE_BYTES / 16;

pragma(inline, true)
ulong2 loadU64x2(const(ubyte)* p) {
    return loadUnaligned!ulong2(cast(const(ulong)*)p);
}

pragma(inline, true)
void storeU64x2(ubyte* p, ulong2 v) {
    storeUnaligned!ulong2(v, cast(ulong*)p);
}

ulong hashPage64kSimd(const(ubyte)* page) {
    ulong2 acc0 = [0x9E3779B97F4A7C15UL, 0xBF58476D1CE4E5B9UL];
    ulong2 acc1 = [0x94D049BB133111EBUL, 0x517CC1B727220A95UL];
    ulong2 mul0 = [0x100000001B3UL, 0x9E3779B97F4A7C15UL];

    for (size_t i = 0; i < WASM_PAGE_BYTES; i += 32) {
        ulong2 v0 = loadU64x2(page + i);
        ulong2 v1 = loadU64x2(page + i + 16);
        acc0 = (acc0 ^ v0) * mul0;
        acc1 = (acc1 + v1) ^ (acc0 >> 23);
    }

    ulong h = acc0[0] ^ (acc0[1] * 0x9E3779B97F4A7C15UL) ^ acc1[0] ^ (acc1[1] >> 17);
    h ^= h >> 30;
    h *= 0xBF58476D1CE4E5B9UL;
    h ^= h >> 27;
    h *= 0x94D049BB133111EBUL;
    return h ^ (h >> 31);
}

bool xorPage64kSimd(const(ubyte)* prevPage, const(ubyte)* currPage, ubyte* xorOut) {
    ulong2 dirtyAcc = [0UL, 0UL];
    for (size_t i = 0; i < WASM_PAGE_BYTES; i += 16) {
        ulong2 p = loadU64x2(prevPage + i);
        ulong2 c = loadU64x2(currPage + i);
        ulong2 x = p ^ c;
        storeU64x2(xorOut + i, x);
        dirtyAcc |= x;
    }
    return (dirtyAcc[0] | dirtyAcc[1]) != 0;
}

pragma(inline, true)
bool isZeroChunk16(const(ubyte)* p) {
    ulong2 v = loadU64x2(p);
    return (v[0] | v[1]) == 0;
}
