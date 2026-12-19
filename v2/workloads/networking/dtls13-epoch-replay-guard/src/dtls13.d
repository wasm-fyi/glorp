module dtls13;

@nogc nothrow:

extern (C) void* memcpy(void* dst, const void* src, size_t n);
extern (C) void* memset(void* dst, int c, size_t n);

enum size_t MAX_EPOCH_SLOTS = 8;
enum size_t MAX_CID_LEN = 8;
enum size_t TAG_LEN = 16;

// RFC 9147 §4.1 DTLSCiphertext unified header bits: 001 C S L E E
enum ubyte UNIFIED_FIXED_MASK = 0xE0;
enum ubyte UNIFIED_FIXED_VAL  = 0x20;
enum ubyte FLAG_CID           = 0x10; // C bit
enum ubyte FLAG_SEQ_16        = 0x08; // S bit (1 = 16-bit seq, 0 = 8-bit seq)
enum ubyte FLAG_LEN           = 0x04; // L bit (1 = 16-bit length present)
enum ubyte EPOCH_LOW_MASK     = 0x03; // E E bits

enum uint DTLS_OK              = 0;
enum uint DTLS_ERR_HEADER      = 1;
enum uint DTLS_ERR_TRUNCATED   = 2;
enum uint DTLS_ERR_NO_EPOCH    = 3;
enum uint DTLS_ERR_REPLAY_DUP  = 4;
enum uint DTLS_ERR_REPLAY_OLD  = 5;
enum uint DTLS_ERR_AUTH_FAIL   = 6;

struct EpochKeySlot {
    ulong epoch;
    uint[4] snKey;
    uint[4] aeadKey;
    uint[3] iv;
    ulong highestSeq;
    ulong replayMask; // 64-bit sliding replay window (bit 0 = highestSeq)
    ulong rxValidCount;
    ulong rxReplayCount;
    ulong rxAuthFailCount;
    bool initialized;
    bool active;
}

struct Dtls13Context {
    EpochKeySlot[MAX_EPOCH_SLOTS] slots;
    ubyte[MAX_CID_LEN] localCid;
    ubyte cidLen;
    ulong currentEpoch;
    ulong nextTxSeq;
}

struct ParsedRecord {
    uint status;
    ulong epoch;
    ulong seq;
    uint payloadLen;
    ubyte contentType;
    bool hasCid;
    bool seq16;
    bool hasLen;
}

pragma(inline, true)
uint rotl32(uint v, uint c) {
    return (v << c) | (v >> (32 - c));
}

pragma(inline, true)
uint loadLe32(const(ubyte)* p) {
    return cast(uint)p[0] |
           (cast(uint)p[1] << 8) |
           (cast(uint)p[2] << 16) |
           (cast(uint)p[3] << 24);
}

pragma(inline, true)
ushort loadBe16(const(ubyte)* p) {
    return cast(ushort)((cast(ushort)p[0] << 8) | cast(ushort)p[1]);
}

pragma(inline, true)
void storeBe16(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v >> 8);
    p[1] = cast(ubyte)(v & 0xFF);
}

pragma(inline, true)
void quarterRound(ref uint a, ref uint b, ref uint c, ref uint d) {
    a += b; d = rotl32(d ^ a, 16);
    c += d; b = rotl32(b ^ c, 12);
    a += b; d = rotl32(d ^ a, 8);
    c += d; b = rotl32(b ^ c, 7);
}

// Compute 2-byte record sequence number mask per RFC 9147 §4.2.3
// using 8-round ChaCha-derived keystream over ciphertext sample[0..15].
ushort computeSnMask(const(uint)* snKey, const(ubyte)* sample16) {
    uint[16] st;
    st[0] = 0x61707865u;
    st[1] = 0x3320646eu;
    st[2] = 0x79622d32u;
    st[3] = 0x6b206574u;
    foreach (i; 0 .. 4) {
        st[4 + i] = snKey[i];
        st[8 + i] = snKey[i] ^ 0xA5A55A5Au;
        st[12 + i] = loadLe32(sample16 + i * 4);
    }

    uint[16] x = st;
    foreach (_; 0 .. 4) {
        quarterRound(x[0], x[4], x[8],  x[12]);
        quarterRound(x[1], x[5], x[9],  x[13]);
        quarterRound(x[2], x[6], x[10], x[14]);
        quarterRound(x[3], x[7], x[11], x[15]);
        quarterRound(x[0], x[5], x[10], x[15]);
        quarterRound(x[1], x[6], x[11], x[12]);
        quarterRound(x[2], x[7], x[8],  x[13]);
        quarterRound(x[3], x[4], x[9],  x[14]);
    }
    uint w = x[0] + st[0];
    return cast(ushort)(w & 0xFFFFu);
}

// Deterministic stream keystream + keyed MAC for DTLS 1.3 record protection
void computeTagAndKeystream(
    const EpochKeySlot* slot,
    ulong seq,
    const(ubyte)* hdr,
    size_t hdrLen,
    const(ubyte)* data,
    size_t dataLen,
    ubyte* outBuf,
    ubyte* outTag,
    bool decrypt
) {
    uint[4] ks;
    uint seqLo = cast(uint)seq;
    uint seqHi = cast(uint)(seq >> 32);
    uint epLo = cast(uint)slot.epoch;

    uint mac0 = 0x9E3779B9u ^ epLo ^ seqLo;
    uint mac1 = 0x85EBCA6Bu ^ seqHi ^ slot.iv[0];
    uint mac2 = 0xC2B2AE35u ^ slot.iv[1] ^ cast(uint)hdrLen;
    uint mac3 = 0x27D4EB2Fu ^ slot.iv[2] ^ cast(uint)dataLen;

    for (size_t i = 0; i < hdrLen; ++i) {
        mac0 = rotl32(mac0 ^ hdr[i], 5) * 0x45D9F3Bu;
        mac1 ^= mac0;
    }

    size_t pos = 0;
    uint ctr = 1;
    while (pos < dataLen) {
        ks[0] = slot.aeadKey[0] ^ seqLo ^ ctr;
        ks[1] = slot.aeadKey[1] ^ seqHi ^ slot.iv[0];
        ks[2] = slot.aeadKey[2] ^ epLo ^ slot.iv[1];
        ks[3] = slot.aeadKey[3] ^ ctr ^ slot.iv[2];
        quarterRound(ks[0], ks[1], ks[2], ks[3]);
        quarterRound(ks[0], ks[1], ks[2], ks[3]);

        for (size_t k = 0; k < 16 && pos < dataLen; ++k, ++pos) {
            ubyte kb = cast(ubyte)((ks[k >> 2] >> ((k & 3) * 8)) & 0xFFu);
            ubyte plainByte;
            if (decrypt) {
                plainByte = cast(ubyte)(data[pos] ^ kb);
                outBuf[pos] = plainByte;
                mac2 = rotl32(mac2 ^ data[pos], 7) + slot.aeadKey[k & 3];
            } else {
                plainByte = data[pos];
                ubyte cipherByte = cast(ubyte)(plainByte ^ kb);
                outBuf[pos] = cipherByte;
                mac2 = rotl32(mac2 ^ cipherByte, 7) + slot.aeadKey[k & 3];
            }
            mac3 ^= rotl32(mac2, 11);
        }
        ctr++;
    }

    quarterRound(mac0, mac1, mac2, mac3);
    quarterRound(mac0, mac1, mac2, mac3);
    uint[4] finalMac = [mac0, mac1, mac2, mac3];
    for (size_t i = 0; i < 4; ++i) {
        outTag[i * 4 + 0] = cast(ubyte)(finalMac[i] & 0xFFu);
        outTag[i * 4 + 1] = cast(ubyte)((finalMac[i] >> 8) & 0xFFu);
        outTag[i * 4 + 2] = cast(ubyte)((finalMac[i] >> 16) & 0xFFu);
        outTag[i * 4 + 3] = cast(ubyte)((finalMac[i] >> 24) & 0xFFu);
    }
}

// Reconstruct full 48-bit sequence number from truncated 8-bit or 16-bit wire value (RFC 9147 §4.2.2)
ulong reconstructSeq48(ulong highestSeq, ushort wireSeq, bool seq16) {
    ulong mask = seq16 ? 0xFFFFUL : 0xFFUL;
    ulong half = seq16 ? 0x8000UL : 0x80UL;
    ulong span = mask + 1UL;
    ulong expectedNext = highestSeq + 1UL;

    // Signed modular distance using sign-extended arithmetic
    long diff = cast(long)(cast(ulong)wireSeq) - cast(long)(expectedNext & mask);
    if (diff >= cast(long)half) {
        diff -= cast(long)span;
    } else if (diff < -cast(long)half) {
        diff += cast(long)span;
    }
    long cand = cast(long)expectedNext + diff;
    if (cand < 0) cand = 0;
    return cast(ulong)cand & 0x0000_FFFF_FFFF_FFFFUL;
}

void dtls13Init(ref Dtls13Context ctx, const(ubyte)* cid, ubyte cidLen) {
    memset(&ctx, 0, Dtls13Context.sizeof);
    ctx.cidLen = cidLen <= MAX_CID_LEN ? cidLen : MAX_CID_LEN;
    if (ctx.cidLen > 0) {
        memcpy(ctx.localCid.ptr, cid, ctx.cidLen);
    }
}

void dtls13InstallEpoch(ref Dtls13Context ctx, ulong epoch, uint seed) {
    size_t slotIdx = cast(size_t)(epoch % MAX_EPOCH_SLOTS);
    EpochKeySlot* s = &ctx.slots[slotIdx];
    memset(s, 0, EpochKeySlot.sizeof);
    s.epoch = epoch;
    s.active = true;
    s.initialized = false;
    foreach (i; 0 .. 4) {
        s.snKey[i] = seed ^ (0x9E3779B9u * cast(uint)(i + 1)) ^ cast(uint)(epoch * 131);
        s.aeadKey[i] = (seed * 0x45D9F3Bu) ^ (0x85EBCA6Bu * cast(uint)(i + 3)) ^ cast(uint)epoch;
    }
    foreach (i; 0 .. 3) {
        s.iv[i] = seed ^ cast(uint)(epoch << (i * 5)) ^ 0xA55AA55Au;
    }
    ctx.currentEpoch = epoch;
    ctx.nextTxSeq = 0;
}

EpochKeySlot* resolveEpochSlot(ref Dtls13Context ctx, ubyte wireEpoch2b) {
    EpochKeySlot* best = null;
    foreach (ref s; ctx.slots) {
        if (!s.active) continue;
        if ((cast(ubyte)(s.epoch & EPOCH_LOW_MASK)) == wireEpoch2b) {
            if (best is null || s.epoch > best.epoch) {
                best = &s;
            }
        }
    }
    return best;
}

// Frame & encrypt a DTLS 1.3 DTLSCiphertext record with unified header + encrypted SN
size_t dtls13FrameRecord(
    ref Dtls13Context ctx,
    ubyte contentType,
    bool useCid,
    bool seq16,
    bool includeLen,
    const(ubyte)* innerPlain,
    size_t innerLen,
    ubyte* outRecord,
    size_t outCap
) {
    size_t slotIdx = cast(size_t)(ctx.currentEpoch % MAX_EPOCH_SLOTS);
    EpochKeySlot* slot = &ctx.slots[slotIdx];
    if (!slot.active) return 0;

    ulong seq = ctx.nextTxSeq++;
    size_t hdrLen = 1 + (useCid ? ctx.cidLen : 0) + (seq16 ? 2 : 1) + (includeLen ? 2 : 0);
    size_t innerPaddedLen = innerLen + 1; // +1 byte content type trailer (RFC 9147 §4)
    size_t totalLen = hdrLen + innerPaddedLen + TAG_LEN;
    if (totalLen > outCap || innerPaddedLen < 16) {
        return 0;
    }

    ubyte hdrByte = cast(ubyte)(UNIFIED_FIXED_VAL | (cast(ubyte)(slot.epoch & EPOCH_LOW_MASK)));
    if (useCid) hdrByte |= FLAG_CID;
    if (seq16) hdrByte |= FLAG_SEQ_16;
    if (includeLen) hdrByte |= FLAG_LEN;

    size_t pos = 0;
    outRecord[pos++] = hdrByte;
    if (useCid && ctx.cidLen > 0) {
        memcpy(outRecord + pos, ctx.localCid.ptr, ctx.cidLen);
        pos += ctx.cidLen;
    }
    size_t seqOff = pos;
    if (seq16) {
        storeBe16(outRecord + pos, cast(ushort)(seq & 0xFFFFu));
        pos += 2;
    } else {
        outRecord[pos++] = cast(ubyte)(seq & 0xFFu);
    }
    if (includeLen) {
        storeBe16(outRecord + pos, cast(ushort)(innerPaddedLen + TAG_LEN));
        pos += 2;
    }

    // Build DTLSInnerPlaintext (content || contentType) in temporary staging inside outRecord
    ubyte[512] tmpPlain = void;
    if (innerPaddedLen > tmpPlain.length) return 0;
    memcpy(tmpPlain.ptr, innerPlain, innerLen);
    tmpPlain[innerLen] = contentType;

    ubyte* cipherDst = outRecord + hdrLen;
    ubyte* tagDst = cipherDst + innerPaddedLen;
    computeTagAndKeystream(slot, seq, outRecord, hdrLen, tmpPlain.ptr, innerPaddedLen, cipherDst, tagDst, false);

    // Encrypt sequence number bytes using ciphertext[0..15] sample (RFC 9147 §4.2.3)
    ushort mask = computeSnMask(slot.snKey.ptr, cipherDst);
    if (seq16) {
        outRecord[seqOff] ^= cast(ubyte)(mask & 0xFFu);
        outRecord[seqOff + 1] ^= cast(ubyte)((mask >> 8) & 0xFFu);
    } else {
        outRecord[seqOff] ^= cast(ubyte)(mask & 0xFFu);
    }

    return totalLen;
}

// Parse, unmask SN, check 64-bit replay window, verify AEAD tag, and commit replay state
ParsedRecord dtls13ReceiveRecord(
    ref Dtls13Context ctx,
    const(ubyte)* rec,
    size_t recLen,
    ubyte* outPlain,
    size_t outCap
) {
    ParsedRecord res;
    res.status = DTLS_ERR_HEADER;
    if (recLen < 2) {
        res.status = DTLS_ERR_TRUNCATED;
        return res;
    }

    ubyte hdr0 = rec[0];
    if ((hdr0 & UNIFIED_FIXED_MASK) != UNIFIED_FIXED_VAL) {
        return res;
    }

    res.hasCid = (hdr0 & FLAG_CID) != 0;
    res.seq16  = (hdr0 & FLAG_SEQ_16) != 0;
    res.hasLen = (hdr0 & FLAG_LEN) != 0;
    ubyte wireEpoch = cast(ubyte)(hdr0 & EPOCH_LOW_MASK);

    EpochKeySlot* slot = resolveEpochSlot(ctx, wireEpoch);
    if (slot is null) {
        res.status = DTLS_ERR_NO_EPOCH;
        return res;
    }
    res.epoch = slot.epoch;

    size_t pos = 1;
    if (res.hasCid) {
        if (pos + ctx.cidLen > recLen) {
            res.status = DTLS_ERR_TRUNCATED;
            return res;
        }
        // Validate CID matches localCid
        foreach (i; 0 .. ctx.cidLen) {
            if (rec[pos + i] != ctx.localCid[i]) {
                res.status = DTLS_ERR_HEADER;
                return res;
            }
        }
        pos += ctx.cidLen;
    }

    size_t seqLen = res.seq16 ? 2 : 1;
    if (pos + seqLen > recLen) {
        res.status = DTLS_ERR_TRUNCATED;
        return res;
    }
    size_t seqOff = pos;
    pos += seqLen;

    size_t cipherAndTagLen;
    if (res.hasLen) {
        if (pos + 2 > recLen) {
            res.status = DTLS_ERR_TRUNCATED;
            return res;
        }
        cipherAndTagLen = loadBe16(rec + pos);
        pos += 2;
        if (pos + cipherAndTagLen > recLen) {
            res.status = DTLS_ERR_TRUNCATED;
            return res;
        }
    } else {
        cipherAndTagLen = recLen - pos;
    }

    if (cipherAndTagLen < TAG_LEN + 16) {
        res.status = DTLS_ERR_TRUNCATED;
        return res;
    }
    size_t hdrLen = pos;
    size_t innerPaddedLen = cipherAndTagLen - TAG_LEN;
    if (innerPaddedLen > outCap) {
        res.status = DTLS_ERR_TRUNCATED;
        return res;
    }

    const(ubyte)* cipherPtr = rec + hdrLen;
    const(ubyte)* wireTag = cipherPtr + innerPaddedLen;

    // Reconstruct unmasked unified header copy for SN unmasking and AAD check
    ubyte[32] unmaskedHdr = void;
    if (hdrLen > unmaskedHdr.length) {
        res.status = DTLS_ERR_HEADER;
        return res;
    }
    memcpy(unmaskedHdr.ptr, rec, hdrLen);

    ushort snMask = computeSnMask(slot.snKey.ptr, cipherPtr);
    ushort wireSeq;
    if (res.seq16) {
        unmaskedHdr[seqOff] ^= cast(ubyte)(snMask & 0xFFu);
        unmaskedHdr[seqOff + 1] ^= cast(ubyte)((snMask >> 8) & 0xFFu);
        wireSeq = loadBe16(unmaskedHdr.ptr + seqOff);
    } else {
        unmaskedHdr[seqOff] ^= cast(ubyte)(snMask & 0xFFu);
        wireSeq = cast(ushort)unmaskedHdr[seqOff];
    }

    ulong seq = slot.initialized
        ? reconstructSeq48(slot.highestSeq, wireSeq, res.seq16)
        : cast(ulong)wireSeq;
    res.seq = seq;

    // Pre-auth replay check against 64-bit sliding window
    if (slot.initialized && seq <= slot.highestSeq) {
        ulong delta = slot.highestSeq - seq;
        if (delta >= 64) {
            slot.rxReplayCount++;
            res.status = DTLS_ERR_REPLAY_OLD;
            return res;
        }
        if (((slot.replayMask >> delta) & 1UL) != 0) {
            slot.rxReplayCount++;
            res.status = DTLS_ERR_REPLAY_DUP;
            return res;
        }
    }

    // Decrypt and verify AEAD tag BEFORE updating replay window
    ubyte[TAG_LEN] calcTag = void;
    computeTagAndKeystream(slot, seq, unmaskedHdr.ptr, hdrLen, cipherPtr, innerPaddedLen, outPlain, calcTag.ptr, true);

    ubyte diff = 0;
    foreach (i; 0 .. TAG_LEN) {
        diff |= calcTag[i] ^ wireTag[i];
    }
    if (diff != 0) {
        slot.rxAuthFailCount++;
        res.status = DTLS_ERR_AUTH_FAIL;
        return res;
    }

    // Commit anti-replay sliding window state
    if (!slot.initialized) {
        slot.highestSeq = seq;
        slot.replayMask = 1UL;
        slot.initialized = true;
    } else if (seq > slot.highestSeq) {
        ulong shift = seq - slot.highestSeq;
        slot.replayMask = (shift >= 64) ? 1UL : ((slot.replayMask << shift) | 1UL);
        slot.highestSeq = seq;
    } else {
        ulong delta = slot.highestSeq - seq;
        slot.replayMask |= (1UL << delta);
    }
    slot.rxValidCount++;

    res.contentType = outPlain[innerPaddedLen - 1];
    res.payloadLen = cast(uint)(innerPaddedLen - 1);
    res.status = DTLS_OK;
    return res;
}
