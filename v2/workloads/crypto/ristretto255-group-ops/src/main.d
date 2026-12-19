module main;

import fe25519;
import edwards;
import ristretto;
import pippenger;
import sha512;

@nogc nothrow:

pragma(inline, true)
ulong mix64(ulong x) {
    x += 0x9e3779b97f4a7c15UL;
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL;
    return x ^ (x >> 31);
}

ulong fold_bytes32(ulong acc, const(ubyte)* b) {
    for (int i = 0; i < 4; i++) {
        ulong w = 0;
        for (int j = 0; j < 8; j++) {
            w |= cast(ulong)b[i * 8 + j] << (8 * j);
        }
        acc = mix64(acc ^ w);
    }
    return acc;
}

bool check_basepoint_rfc9496() {
    // Official RFC 9496 encoding of Ristretto255 basepoint B:
    immutable ubyte[32] exp_b = [
        0xe2, 0xf2, 0xae, 0x0a, 0x6a, 0xbc, 0x4e, 0x71,
        0xa8, 0x84, 0xa9, 0x61, 0xc5, 0x00, 0x51, 0x5f,
        0x58, 0xe3, 0x0b, 0x6a, 0xa5, 0x82, 0xdd, 0x8d,
        0xb6, 0xa6, 0x59, 0x45, 0xe0, 0x8d, 0x2d, 0x76,
    ];
    ubyte[32] enc;
    ristretto_encode(enc.ptr, &GE_BASEPOINT);
    for (int i = 0; i < 32; i++) {
        if (enc[i] != exp_b[i]) return false;
    }

    GeP3 dec;
    if (!ristretto_decode(&dec, enc.ptr)) return false;
    if (!ristretto_eq(&dec, &GE_BASEPOINT)) return false;

    // Non-canonical / negative encoding must fail decode:
    enc[0] ^= 1; // odd s
    if (ristretto_decode(&dec, enc.ptr)) return false;
    return true;
}

extern(C) ulong benchmark() {
    if (!check_basepoint_rfc9496()) return 0xdead0001UL;

    enum size_t NUM_PTS = 64;
    align(16) GeP3[NUM_PTS] points;
    ubyte[32][NUM_PTS] scalars;

    ulong checksum = 0x5249535452455454UL;
    ulong rng = 0x243f6a8885a308d3UL;

    // 1. Derive 64 independent Ristretto255 points via SHA-512 + Elligator-2 hash-to-group,
    // verify encode -> decode -> equals round-trips.
    for (size_t i = 0; i < NUM_PTS; i++) {
        ubyte[16] tag;
        ubyte[64] uniform;
        for (int j = 0; j < 8; j++) {
            rng = mix64(rng ^ i ^ cast(ulong)j);
            tag[j] = cast(ubyte)(rng & 0xFF);
            tag[8 + j] = cast(ubyte)((rng >> 8) & 0xFF);
        }
        sha512_hash(uniform.ptr, tag.ptr, 16);
        ristretto_from_uniform_bytes(&points[i], uniform.ptr);

        ubyte[32] enc;
        ristretto_encode(enc.ptr, &points[i]);
        GeP3 dec;
        if (!ristretto_decode(&dec, enc.ptr)) return 0xdead0010UL + i;
        if (!ristretto_eq(&dec, &points[i])) return 0xdead0050UL + i;

        checksum = fold_bytes32(checksum, enc.ptr);

        // Deterministic 256-bit scalar (top bit cleared to keep < l)
        for (int j = 0; j < 32; j++) {
            rng = mix64(rng + cast(ulong)j);
            scalars[i][j] = cast(ubyte)(rng >> 16);
        }
        scalars[i][31] &= 0x0F;
    }

    // 2. Compute 64-point Pippenger MSM and cross-check against naive scalar-mul sum!
    GeP3 msm_res;
    pippenger_msm64(&msm_res, scalars.ptr, points.ptr, NUM_PTS);

    GeP3 naive_res;
    ge_zero(&naive_res);
    for (size_t i = 0; i < NUM_PTS; i++) {
        GeP3 term;
        ge_scalarmul(&term, scalars[i].ptr, &points[i]);
        ge_add(&naive_res, &naive_res, &term);
    }

    if (!ristretto_eq(&msm_res, &naive_res)) return 0xdead0100UL;

    ubyte[32] msm_enc, naive_enc;
    ristretto_encode(msm_enc.ptr, &msm_res);
    ristretto_encode(naive_enc.ptr, &naive_res);
    for (int i = 0; i < 32; i++) {
        if (msm_enc[i] != naive_enc[i]) return 0xdead0101UL;
    }
    checksum = fold_bytes32(checksum, msm_enc.ptr);

    // 3. Run 8 perturbed 64-point Pippenger MSM batches for sustained multi-scalar workload.
    for (int round = 0; round < 8; round++) {
        for (size_t i = 0; i < NUM_PTS; i++) {
            scalars[i][round & 31] ^= msm_enc[i & 31];
            scalars[i][31] &= 0x0F;
        }
        pippenger_msm64(&msm_res, scalars.ptr, points.ptr, NUM_PTS);
        ristretto_encode(msm_enc.ptr, &msm_res);
        checksum = fold_bytes32(checksum, msm_enc.ptr);
    }

    return checksum;
}
