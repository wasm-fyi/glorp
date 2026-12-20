module main;

import fcs16;
import hdlc;

extern(C) @nogc nothrow:

__gshared ubyte[4096] g_wire;
__gshared ubyte[1500] g_payload;
__gshared ubyte[1500] g_rxPayload;
__gshared HdlcRx g_rx;

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_bytes(ulong h, const ubyte* p, uint n) {
    for (uint i = 0; i < n; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong xorshift64(ref ulong s) {
    ulong x = s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    s = x;
    return x;
}

private ulong runKat(ulong h) {
    // 1. RFC 1662 FCS-16 KAT: "123456789" -> CRC = 0x906E (complemented 0x6F91, good check 0xF0B8)
    static immutable ubyte[9] checkInput = ['1', '2', '3', '4', '5', '6', '7', '8', '9'];
    ushort f = pppFcs16Update(PPP_INIT_FCS16, checkInput.ptr, 9);
    ushort fcsComp = cast(ushort)(f ^ 0xFFFF);
    ubyte[11] withFcs;
    for (uint i = 0; i < 9; i++) withFcs[i] = checkInput[i];
    withFcs[9] = cast(ubyte)(fcsComp & 0xFF);
    withFcs[10] = cast(ubyte)(fcsComp >> 8);
    if (pppFcs16Update(PPP_INIT_FCS16, withFcs.ptr, 11) != PPP_GOOD_FCS16) {
        return 0xDEAD0001UL;
    }

    // 2. Encode payload containing 0x7E, 0x7D, 0x00, 0x11 (XON), 0x13 (XOFF) with full ACCM
    g_payload[0] = 0x7E;
    g_payload[1] = 0x7D;
    g_payload[2] = 0x11;
    g_payload[3] = 0x13;
    g_payload[4] = 0x00;
    g_payload[5] = 0x55;

    HdlcTx tx = HdlcTx(0xFFFFFFFFu, false, false, 0, 0);
    uint wlen = hdlcEncodeFrame(tx, 0x0021, g_payload.ptr, 6, g_wire.ptr, 4096, true);
    if (tx.escapeCount < 7) return 0xDEAD0002UL;

    // Inject unescaped XON/XOFF noise inside frame (must be transparently stripped by RX ACCM)
    ubyte[64] noisy;
    uint nlen = 0;
    noisy[nlen++] = g_wire[0]; // 0x7E
    noisy[nlen++] = 0x11;      // XON noise
    for (uint i = 1; i < wlen - 1; i++) {
        noisy[nlen++] = g_wire[i];
        if (i == 4) noisy[nlen++] = 0x13; // XOFF noise mid-frame
    }
    noisy[nlen++] = g_wire[wlen - 1];

    hdlcRxInit(g_rx, 0xFFFFFFFFu);
    DecodedPppFrame dec;
    bool got = false;
    for (uint i = 0; i < nlen; i++) {
        if (hdlcRxFeedByte(g_rx, noisy[i], dec, g_rxPayload.ptr)) {
            got = true;
        }
    }
    if (!got || g_rx.goodFrames != 1 || g_rx.droppedCtrlBytes != 2 ||
        dec.protocol != 0x0021 || dec.payloadLen != 6) {
        return 0xDEAD0003UL;
    }
    for (uint i = 0; i < 6; i++) {
        if (g_rxPayload[i] != g_payload[i]) return 0xDEAD0004UL;
    }

    // 3. Abort sequence (0x7D 0x7E) followed by clean frame
    ubyte[5] abortSeq = [0x7E, 0xFF, 0x03, 0x7D, 0x7E];
    for (uint i = 0; i < 5; i++) {
        hdlcRxFeedByte(g_rx, abortSeq[i], dec, g_rxPayload.ptr);
    }
    if (g_rx.abortedFrames != 1) return 0xDEAD0005UL;

    // 4. Bit-flip corruption must fail FCS check
    g_wire[5] ^= 0x01;
    for (uint i = 0; i < wlen; i++) {
        hdlcRxFeedByte(g_rx, g_wire[i], dec, g_rxPayload.ptr);
    }
    if (g_rx.badFcsFrames != 1) return 0xDEAD0006UL;

    return fnv1a64_u64(h, cast(ulong)tx.escapeCount);
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    h = runKat(h);
    if ((h >> 16) == 0xDEADUL) return h;

    ulong rng = 0x9E3779B97F4A7C15UL;
    static immutable uint[4] accmModes = [0xFFFFFFFFu, 0x000A0000u, 0x0000FFFFu, 0x00000000u];
    static immutable ushort[4] protos = [0xC021, 0x8021, 0x0021, 0x0057];

    // 320 frames across varying ACCM masks, ACFC/PFC negotiation, back-to-back single-flag framing,
    // occasional injected XON/XOFF bytes, and periodic aborted/corrupted frames.
    for (uint modeIdx = 0; modeIdx < 4; modeIdx++) {
        uint accm = accmModes[modeIdx];
        bool acfc = (modeIdx >= 2);
        bool pfc  = (modeIdx >= 1);

        HdlcTx tx = HdlcTx(accm, acfc, pfc, 0, 0);
        hdlcRxInit(g_rx, accm);

        uint wirePos = 0;
        for (uint f = 0; f < 80; f++) {
            uint plen = 32 + cast(uint)(xorshift64(rng) % 480);
            for (uint i = 0; i < plen; i++) {
                ulong rv = xorshift64(rng);
                // Bias toward HDLC control chars and flags to stress byte-stuffing
                if ((rv & 7) == 0) {
                    g_payload[i] = ((rv & 8) != 0) ? HDLC_FLAG : HDLC_ESCAPE;
                } else if ((rv & 15) == 1) {
                    g_payload[i] = cast(ubyte)(rv & 0x1F);
                } else {
                    g_payload[i] = cast(ubyte)(rv & 0xFF);
                }
            }

            ushort proto = protos[(f + modeIdx) & 3];
            wirePos = 0;
            uint flen = hdlcEncodeFrame(tx, proto, g_payload.ptr, plen, g_wire.ptr, 4096, f == 0 || (f & 3) == 0);

            // Corrupt every 29th frame to test FCS rejection
            bool expectCorrupt = (f % 29 == 13);
            if (expectCorrupt && flen > 6) {
                g_wire[flen / 2] ^= 0x40;
            }

            DecodedPppFrame dec;
            bool decoded = false;
            for (uint i = 0; i < flen; i++) {
                // Inject software flow-control XON if masked in ACCM
                if (i == 3 && ((accm >> 0x11) & 1u) != 0) {
                    hdlcRxFeedByte(g_rx, 0x11, dec, g_rxPayload.ptr);
                }
                if (hdlcRxFeedByte(g_rx, g_wire[i], dec, g_rxPayload.ptr)) {
                    decoded = true;
                    h = fnv1a64_u64(h, cast(ulong)dec.protocol);
                    h = fnv1a64_u64(h, cast(ulong)dec.payloadLen);
                    h = fnv1a64_bytes(h, g_rxPayload.ptr, dec.payloadLen);
                }
            }
            if (!expectCorrupt && !decoded) {
                return 0xDEAD0010UL;
            }
            wirePos += flen;
        }

        h = fnv1a64_u64(h, cast(ulong)tx.bytesWritten);
        h = fnv1a64_u64(h, cast(ulong)tx.escapeCount);
        h = fnv1a64_u64(h, cast(ulong)g_rx.goodFrames);
        h = fnv1a64_u64(h, cast(ulong)g_rx.badFcsFrames);
        h = fnv1a64_u64(h, cast(ulong)g_rx.droppedCtrlBytes);
    }

    return h;
}
