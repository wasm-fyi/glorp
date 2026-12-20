module main;

import crockford;
import bech32;

extern(C) @nogc nothrow:

__gshared ubyte[128] g_enc;
__gshared ubyte[64]  g_dec;
__gshared ubyte[64]  g_prog;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private bool bytesEqual(const(ubyte)* a, const(ubyte)* b, uint n) {
    for (uint i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

private ulong runKat() {
    // 1. Crockford Base32 roundtrip with grouping, check symbol, and I/L/O normalization
    static immutable ubyte[10] raw = [0xDE, 0xAD, 0xBE, 0xEF, 0xCA, 0xFE, 0xBA, 0xBE, 0x01, 0x23];
    CrockfordResult enc = crockfordEncode(&raw[0], 10, &g_enc[0], 128, 4, true);
    if (enc.outLen == 0) return 0xDEAD0001UL;
    CrockfordResult dec = crockfordDecode(&g_enc[0], enc.outLen, &g_dec[0], 64, true);
    if (dec.outLen != 10 || dec.mod37 != enc.mod37 || !bytesEqual(&raw[0], &g_dec[0], 10)) {
        return 0xDEAD0002UL;
    }

    // Ambiguous char normalization: 'i', 'l' -> 1, 'o' -> 0, ignore '-'
    static immutable string tricky = "0oIl-1234*";
    // "00111234" -> 40 bits = 5 bytes; verify decode succeeds cleanly without check
    static immutable string trickyNoChk = "oOiL-1234";
    CrockfordResult dec2 = crockfordDecode(cast(const(ubyte)*) trickyNoChk.ptr, cast(uint) trickyNoChk.length, &g_dec[0], 64, false);
    if (dec2.outLen != 5) return 0xDEAD0003UL;

    // 2. Official BIP-173 / BIP-350 SegWit vectors
    static immutable string bc = "bc";
    static immutable string tb = "tb";
    static immutable string v0Valid = "BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4";
    SegWitResult r0 = decodeSegWitAddress(cast(const(ubyte)*) v0Valid.ptr, cast(uint) v0Valid.length, cast(const(ubyte)*) bc.ptr, 2, &g_prog[0]);
    if (r0.encoding != ENC_BECH32 || r0.witVer != 0 || r0.progLen != 20) return 0xDEAD0010UL;

    // BIP-350 Bech32m v1 Taproot vector
    static immutable string v1Valid = "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0";
    SegWitResult r1 = decodeSegWitAddress(cast(const(ubyte)*) v1Valid.ptr, cast(uint) v1Valid.length, cast(const(ubyte)*) bc.ptr, 2, &g_prog[0]);
    if (r1.encoding != ENC_BECH32M || r1.witVer != 1 || r1.progLen != 32) return 0xDEAD0011UL;

    // Invalid mixed-case must fail
    static immutable string badMix = "tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sL5k7";
    SegWitResult rBad1 = decodeSegWitAddress(cast(const(ubyte)*) badMix.ptr, cast(uint) badMix.length, cast(const(ubyte)*) tb.ptr, 2, &g_prog[0]);
    if (rBad1.encoding != ENC_INVALID) return 0xDEAD0012UL;

    // Invalid v0 with Bech32m checksum must fail
    static immutable string badV0M = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kfqsc3q";
    SegWitResult rBad2 = decodeSegWitAddress(cast(const(ubyte)*) badV0M.ptr, cast(uint) badV0M.length, cast(const(ubyte)*) bc.ptr, 2, &g_prog[0]);
    if (rBad2.encoding != ENC_INVALID) return 0xDEAD0013UL;

    // Re-encode v1 and verify exact match
    uint reLen = encodeSegWitAddress(cast(const(ubyte)*) bc.ptr, 2, r1.witVer, &g_prog[0], r1.progLen, &g_enc[0]);
    if (reLen != v1Valid.length || !bytesEqual(&g_enc[0], cast(const(ubyte)*) v1Valid.ptr, reLen)) {
        return 0xDEAD0014UL;
    }

    return 0;
}

ulong benchmark() {
    ulong err = runKat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325UL;
    ubyte[32] payload;
    static immutable string hrp = "bc";

    // Deterministic sweep across 128 Crockford + ULID + Bech32/Bech32m roundtrips
    uint state = 0x4F3B2A19u;
    for (uint iter = 0; iter < 128; iter++) {
        for (uint j = 0; j < 32; j++) {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            payload[j] = cast(ubyte)(state & 0xFFu);
        }

        // Crockford Base32 roundtrip (varying lengths 10, 15, 20, 25)
        uint len = 10u + (iter & 3u) * 5u;
        CrockfordResult ce = crockfordEncode(&payload[0], len, &g_enc[0], 128, 4, true);
        CrockfordResult cd = crockfordDecode(&g_enc[0], ce.outLen, &g_dec[0], 64, true);
        if (cd.outLen != len || !bytesEqual(&payload[0], &g_dec[0], len)) return 0xDEAD0020UL;
        h = fnv1a64(h, ce.outLen);
        h = fnv1a64(h, ce.mod37);
        for (uint j = 0; j < ce.outLen; j++) h = fnv1a64(h, g_enc[j]);

        // ULID 26-char encoding
        ulong ts48 = (cast(ulong) 0x018F00000000UL) + iter * 1337UL;
        ulong rHi = (cast(ulong) payload[0] << 8) | payload[1];
        ulong rLo = 0;
        for (uint j = 0; j < 8; j++) rLo = (rLo << 8) | payload[2 + j];
        encodeUlid(ts48, rHi, rLo, &g_enc[0]);
        for (uint j = 0; j < 26; j++) h = fnv1a64(h, g_enc[j]);

        // Bech32 (v0, 20B) or Bech32m (v1..v16, 32B) encode + decode
        uint witVer = (iter & 1u) == 0 ? 0u : (1u + (iter & 15u));
        uint pLen = (witVer == 0) ? 20u : 32u;
        uint addrLen = encodeSegWitAddress(cast(const(ubyte)*) hrp.ptr, 2, witVer, &payload[0], pLen, &g_enc[0]);
        SegWitResult sr = decodeSegWitAddress(&g_enc[0], addrLen, cast(const(ubyte)*) hrp.ptr, 2, &g_prog[0]);
        if (sr.encoding == ENC_INVALID || sr.witVer != witVer || sr.progLen != pLen ||
            !bytesEqual(&payload[0], &g_prog[0], pLen)) {
            return 0xDEAD0021UL;
        }
        h = fnv1a64(h, sr.encoding);
        h = fnv1a64(h, sr.witVer);
        h = fnv1a64(h, addrLen);
    }

    return h;
}
