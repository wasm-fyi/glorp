module morton;

import arena;

pragma(inline, true)
ulong splitBy3(uint a) @nogc nothrow {
    ulong x = a & 0xFFFuL;
    x = (x | (x << 16)) & 0x030000FFuL;
    x = (x | (x << 8))  & 0x0300F00FuL;
    x = (x | (x << 4))  & 0x030C30C3uL;
    x = (x | (x << 2))  & 0x09249249uL;
    return x;
}

/// Encodes 12-bit quantized (x, y, z) into 36-bit Z-order Morton code (x at bits 0,3,6...)
ulong encodeMorton12(uint x, uint y, uint z) @nogc nothrow {
    return splitBy3(x) | (splitBy3(y) << 1) | (splitBy3(z) << 2);
}

/// 4-pass 9-bit LSD radix sort over 36-bit Morton codes, followed by in-place deduplication.
/// Returns the number of unique Morton codes in `codes[0 .. unique_count]`.
size_t radixSortAndDeduplicate(Arena* a, ulong[] codes) @nogc nothrow {
    size_t n = codes.length;
    if (n == 0) return 0;

    auto tmp = a.allocSlice!ulong(n);
    uint[512] counts;

    // 4 passes x 9 bits = 36 bits
    for (uint pass = 0; pass < 4; pass++) {
        uint shift = pass * 9;
        for (size_t i = 0; i < 512; i++) counts[i] = 0;

        ulong[] src = (pass & 1) == 0 ? codes : tmp;
        ulong[] dst = (pass & 1) == 0 ? tmp : codes;

        for (size_t i = 0; i < n; i++) {
            uint bucket = cast(uint)((src[i] >> shift) & 0x1FFuL);
            counts[bucket]++;
        }

        uint sum = 0;
        for (size_t i = 0; i < 512; i++) {
            uint c = counts[i];
            counts[i] = sum;
            sum += c;
        }

        for (size_t i = 0; i < n; i++) {
            ulong v = src[i];
            uint bucket = cast(uint)((v >> shift) & 0x1FFuL);
            dst[counts[bucket]++] = v;
        }
    }

    // After 4 passes (even count), result is back in `codes`. Deduplicate in place:
    size_t w = 1;
    for (size_t r = 1; r < n; r++) {
        if (codes[r] != codes[w - 1]) {
            codes[w++] = codes[r];
        }
    }
    return w;
}
