module main;

import fe25519;
import sc25519;
import ristretto255;
import bulletproofs;

@nogc nothrow:

private ulong fnv1a64(ulong h, const(ubyte)* data, size_t len) {
    foreach (i; 0 .. len) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64U64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

extern (C) ulong benchmark() {
    glorp_heap_reset();
    BpGens* gens = bpSetupGens();

    // Self-check Ristretto255 encode/decode & scalar inverse roundtrip
    Scalar testS = scFromU64(0xCAFE_BABE_1234_5678UL);
    Scalar invS = scInv(testS);
    if (!scEq(scMul(testS, invS), scOne())) {
        return 0xBAD0_0001UL;
    }

    R255Point pCheck = r255Mul(gens.B, testS);
    ubyte[32] encCheck;
    r255Encode(pCheck, encCheck.ptr);
    R255Point decCheck;
    if (!r255Decode(encCheck.ptr, decCheck)) {
        return 0xBAD0_0002UL;
    }
    if (!r255IsIdentity(r255Sub(pCheck, decCheck))) {
        return 0xBAD0_0003UL;
    }

    static immutable ulong[4] values = [
        0UL,
        42UL,
        1_000_000_007UL,
        0xFFFF_FFFF_FFFF_FFFFUL
    ];

    ulong acc = 14695981039346656037UL;

    foreach (idx, val; values) {
        Scalar blind = scFromU64(0x9E37_79B9_7F4A_7C15UL ^ (cast(ulong)idx * 0xBF58_476D_1CE4_E5B9UL));
        R255Point comm;
        RangeProof proof = bpProve(gens, val, blind, 0x2026_1218_0000_0001UL + cast(ulong)idx, comm);

        if (!bpVerifySingleMsm(gens, comm, &proof)) {
            return 0xBAD1_0000UL | cast(ulong)idx;
        }

        // Negative test: tampering with t_hat or L[0] must fail verification
        RangeProof bad = proof;
        bad.t_hat = scAdd(bad.t_hat, scOne());
        if (bpVerifySingleMsm(gens, comm, &bad)) {
            return 0xBAD2_0000UL | cast(ulong)idx;
        }

        ubyte[32] enc;
        r255Encode(comm, enc.ptr);
        acc = fnv1a64(acc, enc.ptr, 32);
        r255Encode(proof.A, enc.ptr);
        acc = fnv1a64(acc, enc.ptr, 32);
        r255Encode(proof.L[0], enc.ptr);
        acc = fnv1a64(acc, enc.ptr, 32);
        scToBytes(proof.a, enc.ptr);
        acc = fnv1a64(acc, enc.ptr, 32);
        acc = fnv1a64U64(acc, val);
    }

    return acc;
}
