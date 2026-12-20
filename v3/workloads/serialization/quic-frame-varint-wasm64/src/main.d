module main;

import varint;
import frames;
import ack_tracker;
import packet;

extern(C) @nogc nothrow:

private ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15UL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private int runKAT() {
    // 1. RFC 9000 Section 16 variable-length integer vectors
    ubyte[8] buf;
    ulong val = 0;

    // 0xc2197c5eff14e88c -> 151288809941952652 (8 bytes)
    if (encodeQuicVarint(buf.ptr, 8, 151288809941952652UL) != 8) return -1;
    if (buf[0] != 0xc2 || buf[1] != 0x19 || buf[7] != 0x8c) return -2;
    if (decodeQuicVarint(buf.ptr, 8, &val) != 8 || val != 151288809941952652UL) return -3;

    // 0x9d7f3e7d -> 494878333 (4 bytes)
    if (encodeQuicVarint(buf.ptr, 8, 494878333UL) != 4) return -4;
    if (buf[0] != 0x9d || buf[3] != 0x7d) return -5;
    if (decodeQuicVarint(buf.ptr, 4, &val) != 4 || val != 494878333UL) return -6;

    // 0x7bbd -> 15293 (2 bytes)
    if (encodeQuicVarint(buf.ptr, 8, 15293UL) != 2) return -7;
    if (buf[0] != 0x7b || buf[1] != 0xbd) return -8;
    if (decodeQuicVarint(buf.ptr, 2, &val) != 2 || val != 15293UL) return -9;

    // 0x25 -> 37 (1 byte)
    if (encodeQuicVarint(buf.ptr, 8, 37UL) != 1 || buf[0] != 0x25) return -10;
    if (decodeQuicVarint(buf.ptr, 1, &val) != 1 || val != 37UL) return -11;

    // Non-minimal 2-byte encoding of 37: 0x40 0x25
    ubyte[2] nonMin = [0x40, 0x25];
    if (decodeQuicVarint(nonMin.ptr, 2, &val) != 2 || val != 37UL) return -12;

    // 2. RFC 9000 Appendix A.3 Packet Number Decoding (with sign-extension)
    // largest_pn = 0xa82f30ea, 16-bit truncated = 0x9b32 -> 0xa82f9b32
    if (decodePacketNumber(0xa82f30eaUL, 0x9b32u, 2) != 0xa82f9b32UL) return -13;
    // Wrap-around case: largest_pn = 0x10002, truncated 16-bit = 0xFFFD -> 0x0FFFD? No, 0xFFFD < 0x10002 - 32768 -> 0x0FFFD!
    // Wait: 0x10003 - 0xFFFD = 6 -> should stay 0x0FFFD (not 0x1FFFD!)
    if (decodePacketNumber(0x10002UL, 0xFFFDu, 2) != 0x0FFFDUL) return -14;

    // 3. Explicit sign-extension & saturating float-to-int edge vectors
    if (signExtendVal(0xFEu, 1) != -2L) return -15;
    if (signExtendVal(0x8001u, 2) != -32767L) return -16;
    if (signExtendVal(0xFFFFFFF0u, 4) != -16L) return -17;
    if (satQuantizeI32(1e30) != int.max || satQuantizeI32(-1e30) != int.min) return -18;

    return 0;
}

ulong benchmark() {
    glorp_heap_reset();

    if (runKAT() != 0) return 0xDEAD0001UL;

    enum size_t DATAGRAM_CAP = 2048;
    enum size_t WIRE_CAP = 256 * 1024;
    enum size_t STREAM_REASSEMBLE_CAP = 65536;

    ubyte* payloadScratch = cast(ubyte*)glorp_malloc(DATAGRAM_CAP);
    ubyte* wireBuf = cast(ubyte*)glorp_malloc(WIRE_CAP);
    ubyte* streamReasm = cast(ubyte*)glorp_malloc(STREAM_REASSEMBLE_CAP);
    AckTracker* ackTracker = cast(AckTracker*)glorp_malloc(AckTracker.sizeof);
    if (payloadScratch is null || wireBuf is null || streamReasm is null || ackTracker is null) {
        return 0xDEAD0002UL;
    }

    ackTracker.reset();
    memset(streamReasm, 0, STREAM_REASSEMBLE_CAP);

    ubyte[8] dcid = [0x83, 0x94, 0xc8, 0xf0, 0x3e, 0x51, 0x57, 0x08];
    ubyte[8] scid = [0xf0, 0x67, 0xa5, 0x50, 0x2a, 0x42, 0x62, 0xb5];
    ubyte[128] dataChunk;

    enum uint NUM_PACKETS = 96;
    size_t[NUM_PACKETS] pktOffsets;
    size_t[NUM_PACKETS] pktLens;
    ulong[NUM_PACKETS] expectedPns;
    size_t wirePos = 0;

    ulong rng = 0xCAFEBABE12345678UL;
    ulong largestAcked = 0;
    ulong[4] streamOffsets = [0, 0, 0, 0];
    ulong cryptoOff = 0;

    // Synthesize 96 QUIC packets (coalesced Initial + Handshake + 1-RTT STREAM/ACK_ECN/control frames)
    for (uint i = 0; i < NUM_PACKETS; i++) {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);
        ulong pn = cast(ulong)i * 2UL + (i % 3 == 0 ? 1UL : 0UL);
        expectedPns[i] = pn;

        FrameCursor fc;
        fc.init(payloadScratch, DATAGRAM_CAP);

        QuicFrame f;
        if (i < 4) {
            // Long Header Initial/Handshake CRYPTO + PING + PADDING
            size_t clen = 48 + (i * 16);
            for (size_t k = 0; k < clen; k++) {
                dataChunk[k] = cast(ubyte)((r0 >> ((k & 7) * 8)) ^ (k + i));
            }
            memset(&f, 0, QuicFrame.sizeof);
            f.frameType = FRAME_CRYPTO;
            f.offset = cryptoOff;
            f.data = dataChunk.ptr;
            f.dataLen = clen;
            cryptoOff += clen;
            if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0101UL;

            memset(&f, 0, QuicFrame.sizeof);
            f.frameType = FRAME_PING;
            if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0102UL;

            memset(&f, 0, QuicFrame.sizeof);
            f.frameType = FRAME_PADDING;
            f.paddingCount = 16;
            if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0103UL;

            // Coalesce an Initial + a 1-RTT or Handshake packet inside same datagram
            int wrote = writeLongPacket(
                wireBuf + wirePos, WIRE_CAP - wirePos,
                (i < 2) ? 0 : 2, 0x00000001u,
                dcid.ptr, 8, scid.ptr, 8,
                pn, largestAcked,
                payloadScratch, fc.pos
            );
            if (wrote <= 0) return 0xDEAD0104UL;
            pktOffsets[i] = wirePos;
            pktLens[i] = cast(size_t)wrote;
            wirePos += cast(size_t)wrote;
        } else {
            // 1-RTT Short Header packets with STREAM + ACK_ECN + transport control frames
            uint sidIdx = i & 3;
            ulong sid = cast(ulong)sidIdx * 4UL; // client-initiated bidi streams: 0, 4, 8, 12
            size_t slen = 32 + ((r0 >> 4) & 63);
            for (size_t k = 0; k < slen; k++) {
                dataChunk[k] = cast(ubyte)((r1 >> ((k & 7) * 8)) ^ (k * 13 + i));
            }

            // Record out-of-order arrivals to exercise ACK_ECN multi-range gaps!
            ackTracker.insertPn(pn);
            ackTracker.recordEcn(cast(ubyte)(1 + (i % 3)));
            double latestRtt = 24000.0 + cast(double)((r0 & 0x3FF) * 35);
            double ackDel = cast(double)((r1 & 0xFF) * 20);
            ackTracker.updateRtt(latestRtt, ackDel, 25000.0);

            if ((i & 3) == 0) {
                QuicFrame ackF;
                ackTracker.buildAckEcnFrame(&ackF, cast(ulong)(satQuantizeI32(ackDel / 8.0)));
                if (!encodeQuicFrame(&fc, &ackF)) return 0xDEAD0105UL;
            }

            if (i % 11 == 0) {
                memset(&f, 0, QuicFrame.sizeof);
                f.frameType = FRAME_MAX_DATA;
                f.maxVal = 1048576UL + cast(ulong)i * 8192UL;
                if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0106UL;

                memset(&f, 0, QuicFrame.sizeof);
                f.frameType = FRAME_MAX_STREAM_DATA;
                f.streamId = sid;
                f.maxVal = 262144UL + cast(ulong)i * 4096UL;
                if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0107UL;
            }

            if (i % 19 == 0) {
                memset(&f, 0, QuicFrame.sizeof);
                f.frameType = FRAME_NEW_CID;
                f.cidSeq = i / 19;
                f.retirePriorTo = (i > 19) ? 1 : 0;
                f.cidLen = 8;
                for (ubyte k = 0; k < 8; k++) f.cid[k] = cast(ubyte)(dcid[k] ^ (i + k));
                for (ubyte k = 0; k < 16; k++) f.resetToken[k] = cast(ubyte)(0xA0 + k + i);
                if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0108UL;
            }

            if (i % 23 == 0) {
                memset(&f, 0, QuicFrame.sizeof);
                f.frameType = FRAME_PATH_CHALLENGE;
                for (ubyte k = 0; k < 8; k++) f.pathData[k] = cast(ubyte)((r0 >> (k * 8)) & 0xFF);
                if (!encodeQuicFrame(&fc, &f)) return 0xDEAD0109UL;
            }

            // STREAM frame (with LEN bit on non-final, or omitted LEN when final in packet)
            memset(&f, 0, QuicFrame.sizeof);
            f.frameType = FRAME_STREAM_BASE;
            f.streamId = sid;
            f.offset = streamOffsets[sidIdx];
            f.hasOff = (f.offset > 0);
            f.hasLen = (i & 1) == 0;
            f.fin = (i >= NUM_PACKETS - 4);
            f.data = dataChunk.ptr;
            f.dataLen = slen;
            streamOffsets[sidIdx] += slen;
            if (!encodeQuicFrame(&fc, &f)) return 0xDEAD010AUL;

            if (i == NUM_PACKETS - 1) {
                // Append CONNECTION_CLOSE_T on final packet (Wait: only if STREAM had hasLen!)
                // Above i=95 is odd so hasLen=false -> if we want trailing frame, don't mix with implicit-len STREAM!
            } else if ((i & 1) == 0 && i % 31 == 0) {
                memset(&f, 0, QuicFrame.sizeof);
                f.frameType = FRAME_CONN_CLOSE_T;
                f.errorCode = 0x0A; // FLOW_CONTROL_ERROR
                f.triggerFrameType = FRAME_MAX_DATA;
                const(char)* msg = "credit exhausted";
                f.data = cast(const(ubyte)*)msg;
                f.dataLen = 16;
                if (!encodeQuicFrame(&fc, &f)) return 0xDEAD010BUL;
            }

            int wrote = writeShortPacket(
                wireBuf + wirePos, WIRE_CAP - wirePos,
                dcid.ptr, 8,
                pn, largestAcked,
                payloadScratch, fc.pos
            );
            if (wrote <= 0) return 0xDEAD010CUL;
            pktOffsets[i] = wirePos;
            pktLens[i] = cast(size_t)wrote;
            wirePos += cast(size_t)wrote;
        }

        if (i >= 4 && (i & 7) == 0) {
            largestAcked = pn;
        }
    }

    // Decode all 96 packets, reconstruct packet numbers via sign-extension, decode every frame, reassemble streams
    ulong rxLargestPn = 0;
    bool hasRxPn = false;
    ulong h = 14695981039346656037UL;
    uint totalFramesDecoded = 0;
    ulong ackFramesSeen = 0;
    ulong totalAckRanges = 0;

    for (uint i = 0; i < NUM_PACKETS; i++) {
        const(ubyte)* pkt = wireBuf + pktOffsets[i];
        size_t plen = pktLens[i];

        QuicPacketHeader hdr;
        size_t totalPkt = 0;
        if (!parsePacketHeader(pkt, plen, 8, &hdr, &totalPkt) || totalPkt != plen) {
            return 0xDEAD0201UL;
        }

        ulong fullPn = hasRxPn
            ? decodePacketNumber(rxLargestPn, hdr.truncatedPn, hdr.pnLen)
            : cast(ulong)hdr.truncatedPn;
        if (fullPn != expectedPns[i]) return 0xDEAD0202UL;
        if (!hasRxPn || fullPn > rxLargestPn) {
            rxLargestPn = fullPn;
            hasRxPn = true;
        }

        const(ubyte)* fptr = pkt + hdr.headerSize;
        size_t frem = cast(size_t)hdr.payloadLen;
        size_t foff = 0;

        while (foff < frem) {
            QuicFrame df;
            int consumed = decodeQuicFrame(fptr + foff, frem - foff, &df);
            if (consumed <= 0) return 0xDEAD0203UL;
            foff += cast(size_t)consumed;
            totalFramesDecoded++;

            h = fnv1a64(h, cast(ulong)df.frameType ^ (fullPn << 8));

            if (df.frameType == FRAME_ACK || df.frameType == FRAME_ACK_ECN) {
                ackFramesSeen++;
                totalAckRanges += 1 + df.extraRangeCount;
                h = fnv1a64(h, df.largestAcked ^ df.firstAckRange ^ df.ect0 ^ df.ecnCe);
            } else if (df.frameType >= FRAME_STREAM_BASE && df.frameType <= 0x0F) {
                size_t sidSlot = cast(size_t)(df.streamId >> 2) & 3;
                size_t dstBase = sidSlot * 8192 + cast(size_t)df.offset;
                if (dstBase + df.dataLen <= STREAM_REASSEMBLE_CAP) {
                    memcpy(streamReasm + dstBase, df.data, df.dataLen);
                }
                h = fnv1a64(h, df.streamId ^ df.offset ^ cast(ulong)df.dataLen);
            } else if (df.frameType == FRAME_CRYPTO) {
                h = fnv1a64(h, df.offset ^ cast(ulong)df.dataLen);
            } else if (df.frameType == FRAME_NEW_CID) {
                h = fnv1a64(h, df.cidSeq ^ df.retirePriorTo);
            } else if (df.frameType == FRAME_MAX_DATA || df.frameType == FRAME_MAX_STREAM_DATA) {
                h = fnv1a64(h, df.maxVal);
            }
        }
    }

    long ptoUs = ackTracker.quantizedPtoUs(2);
    h = fnv1a64(h, cast(ulong)ptoUs);
    h = fnv1a64(h, cast(ulong)totalFramesDecoded ^ (ackFramesSeen << 16) ^ (totalAckRanges << 32));
    h = fnv1a64(h, cast(ulong)wirePos);

    for (size_t i = 0; i + 8 <= STREAM_REASSEMBLE_CAP; i += 64) {
        h = fnv1a64(h, *cast(const(ulong)*)(streamReasm + i));
    }

    return h;
}
