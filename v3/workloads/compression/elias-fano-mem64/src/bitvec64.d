module bitvec64;

import ef_types;

@nogc nothrow:

pragma(inline, true)
uint popcnt64(ulong x) {
    x = x - ((x >> 1) & 0x5555555555555555UL);
    x = (x & 0x3333333333333333UL) + ((x >> 2) & 0x3333333333333333UL);
    x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FUL;
    return cast(uint)((x * 0x0101010101010101UL) >> 56);
}

private immutable ubyte[64] DEBRUIJN64 = [
    0,  1, 48,  2, 57, 49, 28,  3,
    61, 58, 50, 42, 38, 29, 17,  4,
    62, 55, 59, 36, 53, 51, 43, 22,
    45, 39, 33, 30, 24, 18, 12,  5,
    63, 47, 56, 27, 60, 41, 37, 16,
    54, 35, 52, 21, 44, 32, 23, 11,
    46, 26, 40, 15, 34, 20, 31, 10,
    25, 14, 19,  9, 13,  8,  7,  6
];

pragma(inline, true)
uint ctz64(ulong x) {
    if (x == 0) return 64;
    ulong lsb = x & (~x + 1);
    return DEBRUIJN64[(lsb * 0x03F79D71B4CB0A89UL) >> 58];
}

pragma(inline, true)
uint floor_log2_64(ulong x) {
    uint r = 0;
    if (x >= (1UL << 32)) { x >>= 32; r += 32; }
    if (x >= (1UL << 16)) { x >>= 16; r += 16; }
    if (x >= (1UL << 8))  { x >>= 8;  r += 8;  }
    if (x >= (1UL << 4))  { x >>= 4;  r += 4;  }
    if (x >= (1UL << 2))  { x >>= 2;  r += 2;  }
    if (x >= (1UL << 1))  { r += 1; }
    return r;
}

/// Select the k-th (0-indexed) set bit inside a single 64-bit word.
/// Requires k < popcnt64(word).
pragma(inline, true)
uint select_in_word64(ulong word, uint k) {
    // Broadword / byte-parallel popcount prefix scan followed by bit clear
    uint b0 = popcnt64(word & 0xFFFFFFFFUL);
    uint shift = 0;
    if (k >= b0) {
        k -= b0;
        word >>= 32;
        shift += 32;
    }
    uint b1 = popcnt64(word & 0xFFFFUL);
    if (k >= b1) {
        k -= b1;
        word >>= 16;
        shift += 16;
    }
    uint b2 = popcnt64(word & 0xFFUL);
    if (k >= b2) {
        k -= b2;
        word >>= 8;
        shift += 8;
    }
    uint byte_val = cast(uint)(word & 0xFFUL);
    while (k > 0) {
        byte_val &= (byte_val - 1u);
        k--;
    }
    return shift + ctz64(cast(ulong)byte_val);
}

/// Read `width` bits (0 <= width <= 64) starting at bit offset `bit_pos`.
pragma(inline, true)
ulong get_bits64(const(ulong)* words, ulong bit_pos, uint width) {
    if (width == 0) return 0;
    ulong word_idx = bit_pos >> 6;
    uint bit_off = cast(uint)(bit_pos & 63UL);
    ulong val = words[word_idx] >> bit_off;
    if (bit_off + width > 64) {
        val |= words[word_idx + 1] << (64u - bit_off);
    }
    ulong mask = (width == 64) ? ~0UL : ((1UL << width) - 1UL);
    return val & mask;
}

/// Write `width` bits (0 <= width <= 64) at bit offset `bit_pos` (assumes target bits are zero).
pragma(inline, true)
void set_bits64(ulong* words, ulong bit_pos, uint width, ulong val) {
    if (width == 0) return;
    ulong word_idx = bit_pos >> 6;
    uint bit_off = cast(uint)(bit_pos & 63UL);
    words[word_idx] |= val << bit_off;
    if (bit_off + width > 64) {
        words[word_idx + 1] |= val >> (64u - bit_off);
    }
}

/// Set single bit at `bit_pos` inside bitvector `words`.
pragma(inline, true)
void set_bit64(ulong* words, ulong bit_pos) {
    words[bit_pos >> 6] |= (1UL << (bit_pos & 63UL));
}

/// Get single bit at `bit_pos`.
pragma(inline, true)
ulong get_bit64(const(ulong)* words, ulong bit_pos) {
    return (words[bit_pos >> 6] >> (bit_pos & 63UL)) & 1UL;
}
