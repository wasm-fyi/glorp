module main;

import argon2_core;

@nogc nothrow:

private ulong fnv1a64(ulong h, const(ubyte)* data, size_t len) {
    foreach (i; 0 .. len) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

extern(C) ulong benchmark() {
    ulong rng = 0x4152474F4E323634UL;
    ulong digest = 14695981039346656037UL;

    ubyte[32] pwd;
    ubyte[16] salt;
    ubyte[64] tag_d;
    ubyte[64] tag_i;

    foreach (i; 0 .. 32) pwd[i] = cast(ubyte)splitmix64(&rng);
    foreach (i; 0 .. 16) salt[i] = cast(ubyte)splitmix64(&rng);

    // Run Argon2d and Argon2i across 2 MiB memory64 segment arena (2048 x 1 KiB blocks, 4 lanes, 3 passes)
    argon2Hash(ARGON2_D, 3, 2048, 4, pwd.ptr, 32, salt.ptr, 16, tag_d.ptr, 32);
    argon2Hash(ARGON2_I, 3, 2048, 4, pwd.ptr, 32, salt.ptr, 16, tag_i.ptr, 32);

    // Also run 64-byte tag derivation with 2 lanes, 1024 blocks, 2 passes
    ubyte[64] tag_d2;
    argon2Hash(ARGON2_D, 2, 1024, 2, pwd.ptr, 24, salt.ptr, 16, tag_d2.ptr, 64);

    digest = fnv1a64(digest, tag_d.ptr, 32);
    digest = fnv1a64(digest, tag_i.ptr, 32);
    digest = fnv1a64(digest, tag_d2.ptr, 64);

    // Verify 64-bit arena addressing invariant (distinct tags for Argon2d vs Argon2i)
    uint same = 1;
    foreach (i; 0 .. 32) {
        if (tag_d[i] != tag_i[i]) same = 0;
    }
    return digest ^ cast(ulong)(same ^ 1);
}
