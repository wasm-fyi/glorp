module noise;

import blake2s;
import x25519;
import chachapoly;

extern(C) @nogc nothrow:

// Noise_IK_25519_ChaChaPoly_BLAKE2s (Noise Protocol Framework rev34)

struct KeyPair {
    ubyte[32] priv;
    ubyte[32] pub;
}

void keyPairFromSeed(KeyPair* kp, const ubyte* seed32) {
    for (size_t i = 0; i < 32; i++) kp.priv[i] = seed32[i];
    kp.priv[0] &= 248;
    kp.priv[31] = cast(ubyte)((kp.priv[31] & 127) | 64);
    x25519Base(kp.pub.ptr, kp.priv.ptr);
}

struct CipherState {
    ubyte[32] k;
    ulong n;
    bool hasKey;
}

void cipherInitEmpty(CipherState* cs) {
    for (size_t i = 0; i < 32; i++) cs.k[i] = 0;
    cs.n = 0;
    cs.hasKey = false;
}

void cipherInitKey(CipherState* cs, const ubyte* key32) {
    for (size_t i = 0; i < 32; i++) cs.k[i] = key32[i];
    cs.n = 0;
    cs.hasKey = true;
}

private void noiseNonce(ulong n, ubyte* nonce12) {
    nonce12[0] = 0; nonce12[1] = 0; nonce12[2] = 0; nonce12[3] = 0;
    for (int i = 0; i < 8; i++) {
        nonce12[4 + i] = cast(ubyte)(n >> (i * 8));
    }
}

void cipherRekey(CipherState* cs) {
    if (!cs.hasKey) return;
    ubyte[12] nonce;
    noiseNonce(ulong.max, nonce.ptr);
    ubyte[32] zeros;
    for (size_t i = 0; i < 32; i++) zeros[i] = 0;
    ubyte[32] outKey;
    ubyte[16] tag;
    aeadChaChaPolyEncrypt(cs.k.ptr, nonce.ptr, null, 0, zeros.ptr, 32, outKey.ptr, tag.ptr);
    for (size_t i = 0; i < 32; i++) cs.k[i] = outKey[i];
}

size_t cipherEncryptWithAd(
    CipherState* cs,
    const ubyte* ad, size_t adLen,
    const ubyte* pt, size_t ptLen,
    ubyte* outBuf
) {
    if (!cs.hasKey) {
        for (size_t i = 0; i < ptLen; i++) outBuf[i] = pt[i];
        return ptLen;
    }
    ubyte[12] nonce;
    noiseNonce(cs.n, nonce.ptr);
    cs.n += 1;
    aeadChaChaPolyEncrypt(cs.k.ptr, nonce.ptr, ad, adLen, pt, ptLen, outBuf, outBuf + ptLen);
    return ptLen + 16;
}

bool cipherDecryptWithAd(
    CipherState* cs,
    const ubyte* ad, size_t adLen,
    const ubyte* ct, size_t ctLen,
    ubyte* ptOut,
    size_t* ptLenOut
) {
    if (!cs.hasKey) {
        for (size_t i = 0; i < ctLen; i++) ptOut[i] = ct[i];
        *ptLenOut = ctLen;
        return true;
    }
    if (ctLen < 16) return false;
    size_t plen = ctLen - 16;
    ubyte[12] nonce;
    noiseNonce(cs.n, nonce.ptr);
    if (!aeadChaChaPolyDecrypt(cs.k.ptr, nonce.ptr, ad, adLen, ct, plen, ct + plen, ptOut)) {
        return false;
    }
    cs.n += 1;
    *ptLenOut = plen;
    return true;
}

struct SymmetricState {
    CipherState cs;
    ubyte[32] ck;
    ubyte[32] h;
}

private static immutable char[33] PROTOCOL_NAME = "Noise_IK_25519_ChaChaPoly_BLAKE2s";

void symInit(SymmetricState* ss) {
    // len("Noise_IK_25519_ChaChaPoly_BLAKE2s") == 33 > HASHLEN(32), so h = HASH(protocol_name)
    blake2s256(cast(const ubyte*)PROTOCOL_NAME.ptr, 33, ss.h.ptr);
    for (size_t i = 0; i < 32; i++) ss.ck[i] = ss.h[i];
    cipherInitEmpty(&ss.cs);
}

void symMixKey(SymmetricState* ss, const ubyte* ikm, size_t ikmLen) {
    ubyte[32] newCk;
    ubyte[32] tempK;
    noiseHkdfBlake2s(ss.ck.ptr, ikm, ikmLen, newCk.ptr, tempK.ptr, null);
    for (size_t i = 0; i < 32; i++) ss.ck[i] = newCk[i];
    cipherInitKey(&ss.cs, tempK.ptr);
}

void symMixHash(SymmetricState* ss, const ubyte* data, size_t len) {
    Blake2sState st;
    blake2sInit(&st, 32);
    blake2sUpdate(&st, ss.h.ptr, 32);
    if (len > 0) blake2sUpdate(&st, data, len);
    blake2sFinal(&st, ss.h.ptr);
}

size_t symEncryptAndHash(SymmetricState* ss, const ubyte* pt, size_t ptLen, ubyte* outBuf) {
    size_t ctLen = cipherEncryptWithAd(&ss.cs, ss.h.ptr, 32, pt, ptLen, outBuf);
    symMixHash(ss, outBuf, ctLen);
    return ctLen;
}

bool symDecryptAndHash(SymmetricState* ss, const ubyte* ct, size_t ctLen, ubyte* ptOut, size_t* ptLenOut) {
    if (!cipherDecryptWithAd(&ss.cs, ss.h.ptr, 32, ct, ctLen, ptOut, ptLenOut)) {
        return false;
    }
    symMixHash(ss, ct, ctLen);
    return true;
}

void symSplit(SymmetricState* ss, CipherState* c1, CipherState* c2) {
    ubyte[32] k1;
    ubyte[32] k2;
    noiseHkdfBlake2s(ss.ck.ptr, null, 0, k1.ptr, k2.ptr, null);
    cipherInitKey(c1, k1.ptr);
    cipherInitKey(c2, k2.ptr);
}

struct HandshakeState {
    SymmetricState sym;
    KeyPair s;
    KeyPair e;
    ubyte[32] rs;
    ubyte[32] re;
    bool hasRs;
    bool hasRe;
    bool initiator;
    ubyte step; // 0 = msg1 (-> e, es, s, ss), 1 = msg2 (<- e, ee, se), 2 = done
}

void handshakeInitIK(
    HandshakeState* hs,
    bool initiator,
    const ubyte* prologue, size_t prologueLen,
    const KeyPair* staticKp,
    const ubyte* remoteStaticPub32
) {
    symInit(&hs.sym);
    symMixHash(&hs.sym, prologue, prologueLen);
    hs.s = *staticKp;
    hs.initiator = initiator;
    hs.step = 0;
    hs.hasRe = false;

    if (initiator) {
        for (size_t i = 0; i < 32; i++) hs.rs[i] = remoteStaticPub32[i];
        hs.hasRs = true;
        symMixHash(&hs.sym, hs.rs.ptr, 32);
    } else {
        hs.hasRs = false;
        symMixHash(&hs.sym, hs.s.pub.ptr, 32);
    }
}

// Initiator writes msg1: -> e, es, s, ss (returns total bytes written)
size_t noiseIKWriteMsg1(
    HandshakeState* hs,
    const KeyPair* ephKp,
    const ubyte* payload, size_t payloadLen,
    ubyte* msgOut
) {
    hs.e = *ephKp;
    size_t off = 0;
    // e
    for (size_t i = 0; i < 32; i++) msgOut[off + i] = hs.e.pub[i];
    symMixHash(&hs.sym, hs.e.pub.ptr, 32);
    off += 32;

    // es = DH(e, rs)
    ubyte[32] dh;
    x25519Scalarmult(dh.ptr, hs.e.priv.ptr, hs.rs.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // s (encrypted static key: 32 + 16 = 48 bytes)
    off += symEncryptAndHash(&hs.sym, hs.s.pub.ptr, 32, msgOut + off);

    // ss = DH(s, rs)
    x25519Scalarmult(dh.ptr, hs.s.priv.ptr, hs.rs.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // payload
    off += symEncryptAndHash(&hs.sym, payload, payloadLen, msgOut + off);
    hs.step = 1;
    return off;
}

// Responder reads msg1: -> e, es, s, ss
bool noiseIKReadMsg1(
    HandshakeState* hs,
    const ubyte* msg, size_t msgLen,
    ubyte* payloadOut, size_t* payloadLenOut
) {
    if (msgLen < 32 + 48 + 16) return false;
    size_t off = 0;
    // e
    for (size_t i = 0; i < 32; i++) hs.re[i] = msg[off + i];
    hs.hasRe = true;
    symMixHash(&hs.sym, hs.re.ptr, 32);
    off += 32;

    // es = DH(s, re)
    ubyte[32] dh;
    x25519Scalarmult(dh.ptr, hs.s.priv.ptr, hs.re.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // s
    size_t slen = 0;
    if (!symDecryptAndHash(&hs.sym, msg + off, 48, hs.rs.ptr, &slen) || slen != 32) {
        return false;
    }
    hs.hasRs = true;
    off += 48;

    // ss = DH(s, rs)
    x25519Scalarmult(dh.ptr, hs.s.priv.ptr, hs.rs.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // payload
    if (!symDecryptAndHash(&hs.sym, msg + off, msgLen - off, payloadOut, payloadLenOut)) {
        return false;
    }
    hs.step = 1;
    return true;
}

// Responder writes msg2: <- e, ee, se, then splits into transport ciphers
size_t noiseIKWriteMsg2(
    HandshakeState* hs,
    const KeyPair* ephKp,
    const ubyte* payload, size_t payloadLen,
    ubyte* msgOut,
    CipherState* c1Out,
    CipherState* c2Out
) {
    hs.e = *ephKp;
    size_t off = 0;
    // e
    for (size_t i = 0; i < 32; i++) msgOut[off + i] = hs.e.pub[i];
    symMixHash(&hs.sym, hs.e.pub.ptr, 32);
    off += 32;

    // ee = DH(e, re)
    ubyte[32] dh;
    x25519Scalarmult(dh.ptr, hs.e.priv.ptr, hs.re.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // se = DH(e, rs)
    x25519Scalarmult(dh.ptr, hs.e.priv.ptr, hs.rs.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // payload
    off += symEncryptAndHash(&hs.sym, payload, payloadLen, msgOut + off);
    symSplit(&hs.sym, c1Out, c2Out);
    hs.step = 2;
    return off;
}

// Initiator reads msg2: <- e, ee, se, then splits into transport ciphers
bool noiseIKReadMsg2(
    HandshakeState* hs,
    const ubyte* msg, size_t msgLen,
    ubyte* payloadOut, size_t* payloadLenOut,
    CipherState* c1Out,
    CipherState* c2Out
) {
    if (msgLen < 32 + 16) return false;
    size_t off = 0;
    // e
    for (size_t i = 0; i < 32; i++) hs.re[i] = msg[off + i];
    hs.hasRe = true;
    symMixHash(&hs.sym, hs.re.ptr, 32);
    off += 32;

    // ee = DH(e, re)
    ubyte[32] dh;
    x25519Scalarmult(dh.ptr, hs.e.priv.ptr, hs.re.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // se = DH(s, re)
    x25519Scalarmult(dh.ptr, hs.s.priv.ptr, hs.re.ptr);
    symMixKey(&hs.sym, dh.ptr, 32);

    // payload
    if (!symDecryptAndHash(&hs.sym, msg + off, msgLen - off, payloadOut, payloadLenOut)) {
        return false;
    }
    symSplit(&hs.sym, c1Out, c2Out);
    hs.step = 2;
    return true;
}
