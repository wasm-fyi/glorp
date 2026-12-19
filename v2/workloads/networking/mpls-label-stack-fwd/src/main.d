module main;

import lfib;

@nogc nothrow:

__gshared LfibTable g_lfib = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

void populateTopology(LfibTable* tbl) {
    lfibInit(tbl);

    // Labels 16..127: P-router Swap with 4-way or 8-way ECMP
    for (uint l = 16; l < 128; ++l) {
        LfibEntry* e = &tbl.entries[l];
        e.valid = true;
        e.op = MplsOp.Swap;
        e.numPaths = cast(ubyte)(4 + (l & 4));
        for (ubyte p = 0; p < e.numPaths; ++p) {
            uint nextLbl = 128 + ((l * 3 + p * 7) & 127);
            e.paths[p] = EcmpPath(cast(ushort)(10 + p), nextLbl, 0x0A100001u + (cast(uint)p << 8) + l);
        }
    }

    // Labels 128..255: FRR / SR-TE SwapPush pushing tunnel bypass label
    for (uint l = 128; l < 256; ++l) {
        LfibEntry* e = &tbl.entries[l];
        e.valid = true;
        e.op = MplsOp.SwapPush;
        e.numPaths = 4;
        e.pushCount = 1;
        e.pushLabels[0] = 256 + ((l + 17) & 127);
        for (ubyte p = 0; p < 4; ++p) {
            uint tunLbl = 384 + ((l + p * 11) & 127);
            e.paths[p] = EcmpPath(cast(ushort)(20 + p), tunLbl, 0x0A200001u + p);
        }
    }

    // Labels 256..511: Penultimate Hop Popping (Pop)
    for (uint l = 256; l < 512; ++l) {
        LfibEntry* e = &tbl.entries[l];
        e.valid = true;
        e.op = MplsOp.Pop;
        e.numPaths = 2;
        e.paths[0] = EcmpPath(30, 0, 0x0A300001u);
        e.paths[1] = EcmpPath(31, 0, 0x0A300002u);
    }

    // Labels 512..639: Ingress Push (2 labels)
    for (uint l = 512; l < 640; ++l) {
        LfibEntry* e = &tbl.entries[l];
        e.valid = true;
        e.op = MplsOp.Push;
        e.numPaths = 4;
        e.pushCount = 2;
        e.pushLabels[1] = 256 + (l & 63);
        for (ubyte p = 0; p < 4; ++p) {
            e.paths[p] = EcmpPath(cast(ushort)(40 + p), 16 + ((l + p * 5) & 63), 0x0A400001u + p);
        }
    }
}

extern(C) ulong benchmark() {
    populateTopology(&g_lfib);

    ulong rng = 0x4D504C534C464942UL;
    ulong checksum = 14695981039346656037UL;

    for (uint round = 0; round < 12; ++round) {
        for (uint p = 0; p < 128; ++p) {
            ulong r0 = splitmix64(&rng);
            ulong r1 = splitmix64(&rng);

            MplsPacket pkt;
            pkt.srcIp = cast(uint)r0;
            pkt.dstIp = cast(uint)(r0 >> 32);
            pkt.srcPort = cast(ushort)r1;
            pkt.dstPort = cast(ushort)(r1 >> 16);
            pkt.proto = ((p & 3) == 0) ? 17 : 6;
            pkt.dscpDelta = cast(byte)((r1 >> 32) & 0xFFu);
            pkt.payloadLen = 64 + (p * 11);

            uint initLabel = 16 + ((p + round * 7) % 600);
            ubyte initTtl = (p % 23 == 22) ? 3 : 64;

            if ((p & 3) == 0) {
                // 3-label stack with RFC 6790 Entropy Label Indicator (7) + EL
                pkt.depth = 3;
                pkt.stack[0] = makeShim(initLabel, cast(ubyte)(p & 7), false, initTtl);
                pkt.stack[1] = makeShim(ELI_LABEL, 0, false, initTtl);
                pkt.stack[2] = makeShim(0x10000u + (cast(uint)r1 & 0xFFFFu), 0, true, initTtl);
            } else if ((p & 1) == 0) {
                // 2-label VPN + Transport stack
                pkt.depth = 2;
                pkt.stack[0] = makeShim(initLabel, cast(ubyte)(p & 7), false, initTtl);
                pkt.stack[1] = makeShim(260 + (p & 31), 2, true, initTtl);
            } else {
                // Single-label stack
                pkt.depth = 1;
                pkt.stack[0] = makeShim(initLabel, cast(ubyte)(p & 7), true, initTtl);
            }

            // Simulate multi-hop LSR traversal (up to 6 hops until Delivered/Drop/Limit)
            for (uint hop = 0; hop < 6; ++hop) {
                FwdDecision dec = mplsForwardStep(&g_lfib, &pkt);
                checksum = fnv1a64(checksum,
                    (cast(ulong)dec.status << 48) |
                    (cast(ulong)dec.outIf << 32) |
                    cast(ulong)dec.ecmpHash);
                if (dec.status != FwdStatus.Forwarded) {
                    break;
                }
                if (pkt.depth > 0) {
                    checksum = fnv1a64(checksum, pkt.stack[0]);
                }
            }
            checksum = fnv1a64(checksum, pkt.depth);
        }
    }

    checksum = fnv1a64(checksum, g_lfib.fwdPackets);
    checksum = fnv1a64(checksum, g_lfib.deliveredIp);
    checksum = fnv1a64(checksum, g_lfib.drops);
    return checksum;
}
