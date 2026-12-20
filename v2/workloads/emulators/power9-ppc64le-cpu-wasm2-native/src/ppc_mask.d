module ppc_mask;

@nogc nothrow:

/// 32-bit left rotation.
uint rotl32(uint x, uint n) {
    n &= 31u;
    if (n == 0) return x;
    return (x << n) | (x >> (32u - n));
}

/// 64-bit left rotation.
ulong rotl64(ulong x, uint n) {
    n &= 63u;
    if (n == 0) return x;
    return (x << n) | (x >> (64u - n));
}

/// Power ISA 32-bit MASK(mb, me) where bit 0 is MSB (0x8000_0000) and bit 31 is LSB (1).
/// Wraps around when mb > me.
uint mask32(uint mb, uint me) {
    mb &= 31u;
    me &= 31u;
    uint m1 = 0xFFFF_FFFFu >> mb;
    uint m2 = 0xFFFF_FFFFu << (31u - me);
    return (mb <= me) ? (m1 & m2) : (m1 | m2);
}

/// Power ISA 64-bit MASK(mb, me) where bit 0 is MSB (1UL << 63) and bit 63 is LSB (1UL).
/// Wraps around when mb > me.
ulong mask64(uint mb, uint me) {
    mb &= 63u;
    me &= 63u;
    ulong m1 = (~0UL) >> mb;
    ulong m2 = (~0UL) << (63u - me);
    return (mb <= me) ? (m1 & m2) : (m1 | m2);
}

/// Power ISA ROTL32 replication into 64-bit intermediate: (rot32 << 32) | rot32.
ulong rotl32Dup(ulong rs, uint sh) {
    uint r = rotl32(cast(uint) rs, sh);
    return (cast(ulong) r << 32) | cast(ulong) r;
}

/// RLWINM: Rotate Left Word Immediate then AND with Mask.
ulong execRlwinm(ulong rs, uint sh, uint mb, uint me) {
    ulong r = rotl32Dup(rs, sh);
    ulong m = mask64(mb + 32u, me + 32u);
    return r & m;
}

/// RLWIMI: Rotate Left Word Immediate then Mask Insert.
ulong execRlwimi(ulong ra, ulong rs, uint sh, uint mb, uint me) {
    ulong r = rotl32Dup(rs, sh);
    ulong m = mask64(mb + 32u, me + 32u);
    return (r & m) | (ra & ~m);
}

/// RLWNM: Rotate Left Word then AND with Mask.
ulong execRlwnm(ulong rs, ulong rb, uint mb, uint me) {
    return execRlwinm(rs, cast(uint)(rb & 31u), mb, me);
}

/// RLDICL: Rotate Left Doubleword Immediate then Clear Left.
ulong execRldicl(ulong rs, uint sh, uint mb) {
    return rotl64(rs, sh) & mask64(mb, 63u);
}

/// RLDICR: Rotate Left Doubleword Immediate then Clear Right.
ulong execRldicr(ulong rs, uint sh, uint me) {
    return rotl64(rs, sh) & mask64(0u, me);
}

/// RLDIC: Rotate Left Doubleword Immediate then Clear.
ulong execRldic(ulong rs, uint sh, uint mb) {
    uint me = 63u - (sh & 63u);
    return rotl64(rs, sh) & mask64(mb, me);
}

/// RLDIMI: Rotate Left Doubleword Immediate then Mask Insert.
ulong execRldimi(ulong ra, ulong rs, uint sh, uint mb) {
    uint me = 63u - (sh & 63u);
    ulong r = rotl64(rs, sh);
    ulong m = mask64(mb, me);
    return (r & m) | (ra & ~m);
}

/// RLDCL: Rotate Left Doubleword then Clear Left.
ulong execRldcl(ulong rs, ulong rb, uint mb) {
    return rotl64(rs, cast(uint)(rb & 63u)) & mask64(mb, 63u);
}

/// RLDCR: Rotate Left Doubleword then Clear Right.
ulong execRldcr(ulong rs, ulong rb, uint me) {
    return rotl64(rs, cast(uint)(rb & 63u)) & mask64(0u, me);
}
