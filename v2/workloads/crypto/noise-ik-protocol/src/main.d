module main;

import blake2s;
import x25519;
import chachapoly;
import noise;

extern(C) @nogc nothrow:

private ulong fnv1aU64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xffUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1aBytes(ulong h, const ubyte* p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private uint verifyKat() {
    // 1. RFC 7693 BLAKE2s-256("abc")
    // Expected: 508c5e8c327c14e2e1a72ba34eeb452f37458b209ed63a294d999b4c86675982
    static immutable ubyte[3] abc = ['a', 'b', 'c'];
    static immutable ubyte[32] expBlake = [
        0x50, 0x8c, 0x5e, 0x8c, 0x32, 0x7c, 0x14, 0xe2,
        0xe1, 0xa7, 0x2b, 0xa3, 0x4e, 0xeb, 0x45, 0x2f,
        0x37, 0x45, 0x8b, 0x20, 0x9e, 0xd6, 0x3a, 0x29,
        0x4d, 0x99, 0x9b, 0x4c, 0x86, 0x67, 0x59, 0x82
    ];
    ubyte[32] bOut;
    blake2s256(abc.ptr, 3, bOut.ptr);
    for (size_t i = 0; i < 32; i++) {
        if (bOut[i] != expBlake[i]) return 0xDEAD0001u;
    }

    // 2. RFC 7748 Section 6.1 X25519 Test Vector
    static immutable ubyte[32] alicePriv = [
        0x77, 0x07, 0x6d, 0x0a, 0x73, 0x18, 0xa5, 0x7d,
        0x3c, 0x16, 0xc1, 0x72, 0x51, 0xb2, 0x66, 0x45,
        0xdf, 0x4c, 0x2f, 0x87, 0xeb, 0xc0, 0x99, 0x2a,
        0xb1, 0x77, 0xfb, 0xa5, 0x1d, 0xb9, 0x2c, 0x2a
    ];
    static immutable ubyte[32] expAlicePub = [
        0x85, 0x20, 0xf0, 0x09, 0x89, 0x30, 0xa7, 0x54,
        0x74, 0x8b, 0x7d, 0xdc, 0xb4, 0x3e, 0xf7, 0x5a,
        0x0d, 0xbf, 0x3a, 0x0d, 0x26, 0x38, 0x1a, 0xf4,
        0xeb, 0xa4, 0xa9, 0x8e, 0xaa, 0x9b, 0x4e, 0x6a
    ];
    static immutable ubyte[32] bobPub = [
        0xde, 0x9e, 0xdb, 0x7d, 0x7b, 0x7d, 0xc1, 0xb4,
        0xd3, 0x5b, 0x61, 0xc2, 0xec, 0xe4, 0x35, 0x37,
        0x3f, 0x83, 0x43, 0xc8, 0x5b, 0x78, 0x67, 0x4d,
        0xad, 0xfc, 0x7e, 0x14, 0x6f, 0x88, 0x2b, 0x4f
    ];
    static immutable ubyte[32] expShared = [
        0x4a, 0x5d, 0x9d, 0x5b, 0xa4, 0xce, 0x2d, 0xe1,
        0x72, 0x8e, 0x3b, 0xf4, 0x80, 0x35, 0x0f, 0x25,
        0xe0, 0x7e, 0x21, 0xc9, 0x47, 0xd1, 0x9e, 0x33,
        0x76, 0xf0, 0x9b, 0x3c, 0x1e, 0x16, 0x17, 0x42
    ];
    ubyte[32] aPub, sharedSec;
    x25519Base(aPub.ptr, alicePriv.ptr);
    for (size_t i = 0; i < 32; i++) {
        if (aPub[i] != expAlicePub[i]) return 0xDEAD0002u;
    }
    x25519Scalarmult(sharedSec.ptr, alicePriv.ptr, bobPub.ptr);
    for (size_t i = 0; i < 32; i++) {
        if (sharedSec[i] != expShared[i]) return 0xDEAD0003u;
    }

    // 3. RFC 8439 Section 2.8.2 ChaCha20-Poly1305 AEAD Test Vector (partial snippet check: key/nonce/aad/pt)
    static immutable ubyte[32] aeadKey = [
        0x80, 0x81, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
        0x88, 0x89, 0x8a, 0x8b, 0x8c, 0x8d, 0x8e, 0x8f,
        0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97,
        0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f
    ];
    static immutable ubyte[12] aeadNonce = [
        0x07, 0x00, 0x00, 0x00, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46, 0x47
    ];
    static immutable ubyte[12] aeadAd = [
        0x50, 0x51, 0x52, 0x53, 0xc0, 0xc1, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7
    ];
    static immutable ubyte[16] aeadPt = [
        0x4c, 0x61, 0x64, 0x69, 0x65, 0x73, 0x20, 0x61,
        0x6e, 0x64, 0x20, 0x47, 0x65, 0x6e, 0x74, 0x6c
    ];
    ubyte[16] aeadCt, aeadDec, aeadTag;
    aeadChaChaPolyEncrypt(aeadKey.ptr, aeadNonce.ptr, aeadAd.ptr, 12, aeadPt.ptr, 16, aeadCt.ptr, aeadTag.ptr);
    // First 16 bytes of RFC 8439 ciphertext: d3 1a 8d 34 64 8e 60 db 7b 86 af bc 53 ef 7e c2
    static immutable ubyte[16] expCt0 = [
        0xd3, 0x1a, 0x8d, 0x34, 0x64, 0x8e, 0x60, 0xdb,
        0x7b, 0x86, 0xaf, 0xbc, 0x53, 0xef, 0x7e, 0xc2
    ];
    for (size_t i = 0; i < 16; i++) {
        if (aeadCt[i] != expCt0[i]) return 0xDEAD0004u;
    }
    if (!aeadChaChaPolyDecrypt(aeadKey.ptr, aeadNonce.ptr, aeadAd.ptr, 12, aeadCt.ptr, 16, aeadTag.ptr, aeadDec.ptr)) {
        return 0xDEAD0005u;
    }
    for (size_t i = 0; i < 16; i++) {
        if (aeadDec[i] != aeadPt[i]) return 0xDEAD0006u;
    }

    return 0;
}

private __gshared ubyte[1024] g_msgBuf;
private __gshared ubyte[1024] g_ptBuf;
private __gshared ubyte[1024] g_decBuf;

ulong benchmark() {
    uint err = verifyKat();
    if (err != 0) return cast(ulong)err;

    ulong acc = 14695981039346656037UL;
    ulong rng = 0x3c6ef372fe94f82aUL;

    // Drive 6 independent Noise_IK_25519_ChaChaPoly_BLAKE2s handshakes + forward-secret transport sessions
    for (uint sess = 0; sess < 6; sess++) {
        ubyte[32] seedIS, seedRS, seedIE, seedRE;
        for (size_t i = 0; i < 32; i++) {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            seedIS[i] = cast(ubyte)(rng >> 32);
            seedRS[i] = cast(ubyte)(rng >> 40);
            seedIE[i] = cast(ubyte)(rng >> 48);
            seedRE[i] = cast(ubyte)(rng >> 56);
        }

        KeyPair kpIS, kpRS, kpIE, kpRE;
        keyPairFromSeed(&kpIS, seedIS.ptr);
        keyPairFromSeed(&kpRS, seedRS.ptr);
        keyPairFromSeed(&kpIE, seedIE.ptr);
        keyPairFromSeed(&kpRE, seedRE.ptr);

        // Build deterministic session prologue incorporating quantized float RTT metric & sign-extended status tag
        ubyte[24] prologue;
        double rttMs = 12.75 + cast(double)sess * 3.625;
        int quantRtt = cast(int)(rttMs * 16.0); // saturating float-to-int
        byte signedTag = cast(byte)(-64 + cast(int)sess * 19);
        int extTag = cast(int)signedTag;        // sign-extension
        for (size_t i = 0; i < 24; i++) {
            prologue[i] = cast(ubyte)((quantRtt + extTag + cast(int)i * 11) & 0xff);
        }

        HandshakeState hsInit, hsResp;
        handshakeInitIK(&hsInit, true, prologue.ptr, 24, &kpIS, kpRS.pub.ptr);
        handshakeInitIK(&hsResp, false, prologue.ptr, 24, &kpRS, null);

        // Message 1: -> e, es, s, ss (with 64-byte handshake payload)
        size_t p1Len = 64 + sess * 8;
        for (size_t i = 0; i < p1Len; i++) {
            rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17;
            g_ptBuf[i] = cast(ubyte)(rng >> 24);
        }
        size_t m1Len = noiseIKWriteMsg1(&hsInit, &kpIE, g_ptBuf.ptr, p1Len, g_msgBuf.ptr);
        acc = fnv1aBytes(acc, g_msgBuf.ptr, m1Len);

        size_t dec1Len = 0;
        if (!noiseIKReadMsg1(&hsResp, g_msgBuf.ptr, m1Len, g_decBuf.ptr, &dec1Len) || dec1Len != p1Len) {
            return 0xDEAD0007UL;
        }
        for (size_t i = 0; i < p1Len; i++) {
            if (g_decBuf[i] != g_ptBuf[i]) return 0xDEAD0008UL;
        }
        // Verify mutual auth: responder authenticated initiator static pubkey
        for (size_t i = 0; i < 32; i++) {
            if (hsResp.rs[i] != kpIS.pub[i]) return 0xDEAD0009UL;
        }

        // Message 2: <- e, ee, se, Split()
        size_t p2Len = 48 + sess * 12;
        for (size_t i = 0; i < p2Len; i++) {
            g_ptBuf[i] = cast(ubyte)((i * 17 + sess * 5) & 0xff);
        }
        CipherState respC1, respC2, initC1, initC2;
        size_t m2Len = noiseIKWriteMsg2(&hsResp, &kpRE, g_ptBuf.ptr, p2Len, g_msgBuf.ptr, &respC1, &respC2);
        acc = fnv1aBytes(acc, g_msgBuf.ptr, m2Len);

        size_t dec2Len = 0;
        if (!noiseIKReadMsg2(&hsInit, g_msgBuf.ptr, m2Len, g_decBuf.ptr, &dec2Len, &initC1, &initC2) || dec2Len != p2Len) {
            return 0xDEAD000AUL;
        }
        for (size_t i = 0; i < p2Len; i++) {
            if (g_decBuf[i] != g_ptBuf[i]) return 0xDEAD000BUL;
        }

        // Verify identical handshake hashes
        for (size_t i = 0; i < 32; i++) {
            if (hsInit.sym.h[i] != hsResp.sym.h[i]) return 0xDEAD000CUL;
        }
        acc = fnv1aBytes(acc, hsInit.sym.h.ptr, 32);

        // Exchange 4 bidirectional transport frames, then rekey and verify forward-secret frame
        for (uint f = 0; f < 4; f++) {
            size_t flen = 128 + f * 64;
            for (size_t i = 0; i < flen; i++) {
                g_ptBuf[i] = cast(ubyte)((i * 23 + f * 41 + sess) & 0xff);
            }
            if ((f & 1) == 0) {
                size_t clen = cipherEncryptWithAd(&initC1, prologue.ptr, 8, g_ptBuf.ptr, flen, g_msgBuf.ptr);
                size_t dlen = 0;
                if (!cipherDecryptWithAd(&respC1, prologue.ptr, 8, g_msgBuf.ptr, clen, g_decBuf.ptr, &dlen) || dlen != flen) {
                    return 0xDEAD000DUL;
                }
                acc = fnv1aBytes(acc, g_msgBuf.ptr, clen);
            } else {
                size_t clen = cipherEncryptWithAd(&respC2, prologue.ptr, 8, g_ptBuf.ptr, flen, g_msgBuf.ptr);
                size_t dlen = 0;
                if (!cipherDecryptWithAd(&initC2, prologue.ptr, 8, g_msgBuf.ptr, clen, g_decBuf.ptr, &dlen) || dlen != flen) {
                    return 0xDEAD000EUL;
                }
                acc = fnv1aBytes(acc, g_msgBuf.ptr, clen);
            }
            for (size_t i = 0; i < flen; i++) {
                if (g_decBuf[i] != g_ptBuf[i]) return 0xDEAD000FUL;
            }
        }

        // Rekey c1 & c2 and verify post-rekey transport
        cipherRekey(&initC1);
        cipherRekey(&respC1);
        size_t rkLen = cipherEncryptWithAd(&initC1, null, 0, g_ptBuf.ptr, 64, g_msgBuf.ptr);
        size_t rkDec = 0;
        if (!cipherDecryptWithAd(&respC1, null, 0, g_msgBuf.ptr, rkLen, g_decBuf.ptr, &rkDec) || rkDec != 64) {
            return 0xDEAD0010UL;
        }
        acc = fnv1aBytes(acc, g_msgBuf.ptr, rkLen);
    }

    return acc;
}
