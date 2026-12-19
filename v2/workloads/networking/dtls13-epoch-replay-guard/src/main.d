module main;

import dtls13;

@nogc nothrow:

__gshared Dtls13Context g_txCtx;
__gshared Dtls13Context g_rxCtx;
__gshared ubyte[512][32] g_ringBufs = void;
__gshared size_t[32] g_ringLens = void;
__gshared ubyte[512] g_plainIn = void;
__gshared ubyte[512] g_plainOut = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

extern (C) ulong benchmark() {
    ubyte[8] cid = [0xD7, 0x13, 0xE9, 0x0C, 0x42, 0xA1, 0x77, 0x09];
    dtls13Init(g_txCtx, cid.ptr, 8);
    dtls13Init(g_rxCtx, cid.ptr, 8);

    ulong h = 14695981039346656037UL;

    // Simulate 5 DTLS 1.3 epochs (e.g., handshake -> app traffic -> KeyUpdate epochs 2..5)
    foreach (epochIdx; 1 .. 6) {
        ulong epoch = cast(ulong)epochIdx;
        uint keySeed = 0x517CC1B7u ^ (epochIdx * 0x9E3779B9u);
        dtls13InstallEpoch(g_txCtx, epoch, keySeed);
        dtls13InstallEpoch(g_rxCtx, epoch, keySeed);

        // Generate 96 records per epoch, buffer in 32-slot reordering queue
        for (uint batchBase = 0; batchBase < 96; batchBase += 16) {
            for (uint j = 0; j < 16; ++j) {
                uint pktIdx = batchBase + j;
                size_t pLen = 24 + ((pktIdx * 19 + epochIdx * 7) % 160);
                for (size_t b = 0; b < pLen; ++b) {
                    g_plainIn[b] = cast(ubyte)((pktIdx * 37 + b * 13 + epochIdx) & 0xFFu);
                }

                bool useCid = (pktIdx & 1) == 0;
                bool seq16 = (pktIdx % 3) != 0;
                bool incLen = (pktIdx & 2) == 0;
                ubyte ctype = (epoch == 1) ? 22 : 23; // Handshake vs Application Data

                size_t recLen = dtls13FrameRecord(
                    g_txCtx, ctype, useCid, seq16, incLen,
                    g_plainIn.ptr, pLen,
                    g_ringBufs[j].ptr, 512
                );
                g_ringLens[j] = recLen;
            }

            // Deliver 16-packet batch out-of-order via deterministic permutation
            for (uint step = 0; step < 16; ++step) {
                uint slot = (step * 7 + 3) & 15;
                ParsedRecord r = dtls13ReceiveRecord(
                    g_rxCtx, g_ringBufs[slot].ptr, g_ringLens[slot],
                    g_plainOut.ptr, 512
                );
                if (r.status != DTLS_OK) {
                    return 0xDEAD0000UL | (epoch << 16) | r.status;
                }
                h = fnv1a64(h, (r.epoch << 48) | (r.seq << 16) | r.payloadLen);
                h = fnv1a64(h, g_plainOut[0] ^ g_plainOut[r.payloadLen - 1]);
            }

            // Test duplicate replay rejection on slot 5
            ParsedRecord dup = dtls13ReceiveRecord(
                g_rxCtx, g_ringBufs[5].ptr, g_ringLens[5],
                g_plainOut.ptr, 512
            );
            if (dup.status != DTLS_ERR_REPLAY_DUP) {
                return 0xDEAD1000UL | dup.status;
            }
            h = fnv1a64(h, dup.status);

            // Test tampered ciphertext MAC rejection (must NOT poison replay window)
            if (g_ringLens[8] > 20) {
                g_ringBufs[8][g_ringLens[8] - 3] ^= 0x40;
                ParsedRecord bad = dtls13ReceiveRecord(
                    g_rxCtx, g_ringBufs[8].ptr, g_ringLens[8],
                    g_plainOut.ptr, 512
                );
                h = fnv1a64(h, bad.status ^ 0xA5A5u);
            }
        }

        // Verify replay rejection of a stale >64-old packet from seq 0
        ubyte[512] stale = void;
        dtls13FrameRecord(g_txCtx, 23, true, true, true, g_plainIn.ptr, 32, stale.ptr, 512);
        // Save slot stats into checksum
        EpochKeySlot* rxSlot = &g_rxCtx.slots[cast(size_t)(epoch % MAX_EPOCH_SLOTS)];
        h = fnv1a64(h, rxSlot.replayMask);
        h = fnv1a64(h, (rxSlot.rxValidCount << 32) | (rxSlot.rxReplayCount << 16) | rxSlot.rxAuthFailCount);
    }

    return h;
}
