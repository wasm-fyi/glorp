module main;

import uhci_types;
import uhci_hc;

private __gshared UhciController g_hc;

pragma(inline, true)
private ulong mix64(ulong h, ulong v) nothrow @nogc {
    h ^= v;
    h *= 0x100000001B3UL;
    return h;
}

private void buildUsbSchedule(ref UhciController hc, uint seed) nothrow @nogc {
    hc.reset(seed);

    // Register 4 USB endpoints:
    // 0: Dev 1 EP0 Control
    // 1: Dev 2 EP1 Isochronous Audio OUT
    // 2: Dev 3 EP1 Interrupt HID IN
    // 3: Dev 4 EP2 Bulk Mass-Storage IN/OUT
    hc.endpoints[0] = UsbEndpoint(1, 0, 0, 0, 0x10, 0x0F, 0, 0);
    hc.endpoints[1] = UsbEndpoint(2, 1, 0, 1, 0x40, 0x00, 0, 0);
    hc.endpoints[2] = UsbEndpoint(3, 1, 0, 3, 0x80, 0x07, 0, 0);
    hc.endpoints[3] = UsbEndpoint(4, 2, 0, 2, 0xC0, 0x03, 0, 0);
    hc.numEndpoints = 4;

    // Populate initial DMA RAM payloads for OUT/SETUP TDs
    uint rng = seed;
    foreach (i; 0 .. 16384u) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        hc.dmaRam[i] = cast(ubyte)(rng & 0xFFu);
    }

    // QH 0: Interrupt 8ms poll tree -> QH 1: Control -> QH 2: Bulk
    hc.qhs[0].headLink = hc.qhPtr(1);
    hc.qhs[1].headLink = hc.qhPtr(2);
    hc.qhs[2].headLink = LINK_TERMINATE;

    // Control TD chain (SETUP -> DATA1 IN -> DATA1 OUT status)
    hc.tds[0].linkPtr    = hc.tdPtr(1, true);
    hc.tds[0].ctrlStatus = TD_ACTIVE | (3u << TD_CERR_SHIFT);
    hc.tds[0].token      = makeToken(PID_SETUP, 1, 0, 0, 8);
    hc.tds[0].bufferPtr  = 0x0100;

    hc.tds[1].linkPtr    = hc.tdPtr(2, true);
    hc.tds[1].ctrlStatus = TD_ACTIVE | (3u << TD_CERR_SHIFT);
    hc.tds[1].token      = makeToken(PID_IN, 1, 0, 1, 18);
    hc.tds[1].bufferPtr  = 0x2000;

    hc.tds[2].linkPtr    = LINK_TERMINATE;
    hc.tds[2].ctrlStatus = TD_ACTIVE | TD_IOC | (3u << TD_CERR_SHIFT);
    hc.tds[2].token      = makeToken(PID_OUT, 1, 0, 1, 0);
    hc.tds[2].bufferPtr  = 0x0200;
    hc.qhs[1].elementLink = hc.tdPtr(0, true);

    // Bulk TD chain: 160 TDs (alternating OUT and IN, depth-first)
    foreach (i; 0 .. 160u) {
        uint idx = 10u + i;
        bool isLast = (i == 159u);
        hc.tds[idx].linkPtr = isLast ? LINK_TERMINATE : hc.tdPtr(idx + 1u, true);
        hc.tds[idx].ctrlStatus = TD_ACTIVE | TD_SPD | (3u << TD_CERR_SHIFT)
                               | ((i & 7u) == 7u ? TD_IOC : 0u);
        ubyte pid = (i & 1u) == 0 ? PID_OUT : PID_IN;
        uint len = 32u + ((i * 7u) & 31u);
        hc.tds[idx].token = makeToken(pid, 4, 2, cast(ubyte)(i & 1u), len);
        hc.tds[idx].bufferPtr = 0x4000u + (i * 64u);
    }
    hc.qhs[2].elementLink = hc.tdPtr(10, true);

    // Interrupt HID TDs (64 TDs)
    foreach (i; 0 .. 64u) {
        uint idx = 200u + i;
        bool isLast = (i == 63u);
        hc.tds[idx].linkPtr = isLast ? LINK_TERMINATE : hc.tdPtr(idx + 1u, false);
        hc.tds[idx].ctrlStatus = TD_ACTIVE | TD_LS | TD_IOC | (3u << TD_CERR_SHIFT);
        hc.tds[idx].token = makeToken(PID_IN, 3, 1, cast(ubyte)(i & 1u), 8);
        hc.tds[idx].bufferPtr = 0x8000u + (i * 16u);
    }
    hc.qhs[0].elementLink = hc.tdPtr(200, false);

    // Isochronous TDs per frame (128 rotating ISO TDs linked ahead of QH0)
    foreach (i; 0 .. 128u) {
        uint idx = 300u + i;
        hc.tds[idx].linkPtr = hc.qhPtr(0);
        hc.tds[idx].ctrlStatus = TD_ACTIVE | TD_ISO | ((i & 15u) == 0 ? TD_IOC : 0u);
        hc.tds[idx].token = makeToken(PID_OUT, 2, 1, 0, 48);
        hc.tds[idx].bufferPtr = 0x0400u + ((i & 31u) * 64u);
    }

    // Populate 1024-entry 1ms frame list
    foreach (f; 0 .. FRAME_COUNT) {
        if ((f & 7u) == 0) {
            // Every 8ms: Isochronous TD -> Interrupt QH -> Control QH -> Bulk QH
            uint isoIdx = 300u + ((f >> 3) & 127u);
            hc.frameList[f] = hc.tdPtr(isoIdx, false);
        } else {
            hc.frameList[f] = hc.qhPtr(1);
        }
    }
}

extern(C) ulong benchmark() nothrow @nogc {
    ulong total = 0xCBF29CE484222325UL;
    immutable uint[2] seeds = [0x0110CAFEu, 0x1D11BEEFu];

    foreach (run; 0 .. 2) {
        buildUsbSchedule(g_hc, seeds[run]);
        foreach (f; 0 .. 512u) {
            g_hc.stepFrame();
        }

        total = mix64(total, g_hc.tdsProcessed);
        total = mix64(total, g_hc.tdsCompleted);
        total = mix64(total, g_hc.iocCount);
        total = mix64(total, g_hc.nakCount);
        total = mix64(total, g_hc.crc5Ok);
        total = mix64(total, g_hc.crc16Ok);
        total = mix64(total, g_hc.bitstuffDetected);
        total = mix64(total, g_hc.stuffedBitsTotal);
        foreach (i; 0 .. 4) {
            total = mix64(total, g_hc.endpoints[i].txCount);
            total = mix64(total, g_hc.endpoints[i].rxCount);
        }
        // Fold received IN DMA RAM
        for (uint i = 0x2000u; i < 0x9000u; i += 32u) {
            uint word = *cast(uint*)&g_hc.dmaRam[i];
            total = mix64(total, word);
        }
    }

    return total;
}
