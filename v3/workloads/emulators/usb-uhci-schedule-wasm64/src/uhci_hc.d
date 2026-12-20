module uhci_hc;

import uhci_types;
import usb_wire;

// Descriptor addresses in unified address space:
// 0x00000..0x0FFFF: DMA payload RAM (64KB)
// 0x10000..0x1FFFF: QH pool (64 * 16 bytes)
// 0x20000..0x2FFFF: TD pool (512 * 16 bytes)
enum uint QH_BASE = 0x10000u;
enum uint TD_BASE = 0x20000u;

struct UhciController {
    uint[FRAME_COUNT] frameList;
    QueueHead[MAX_QHS] qhs;
    TransferDescriptor[MAX_TDS] tds;
    ubyte[DMA_RAM_BYTES] dmaRam;
    UsbEndpoint[8] endpoints;
    uint numEndpoints;

    uint frnum;
    uint usbCmd;
    uint usbSts;
    uint sofMod;

    // Telemetry
    uint tdsProcessed;
    uint tdsCompleted;
    uint iocCount;
    uint nakCount;
    uint crc5Ok;
    uint crc16Ok;
    uint bitstuffDetected;
    uint stuffedBitsTotal;
    uint noiseSeed;

    void reset(uint seed) nothrow @nogc {
        frameList[] = LINK_TERMINATE;
        foreach (ref q; qhs) {
            q.headLink = LINK_TERMINATE;
            q.elementLink = LINK_TERMINATE;
            q.tag = 0;
            q.pad = 0;
        }
        foreach (ref t; tds) {
            t.linkPtr = LINK_TERMINATE;
            t.ctrlStatus = 0;
            t.token = 0;
            t.bufferPtr = 0;
        }
        dmaRam[] = 0;
        foreach (ref e; endpoints) {
            e.devAddr = 0;
            e.epNum = 0;
            e.dataToggle = 0;
            e.kind = 0;
            e.cursor = 0;
            e.nakPattern = 0;
            e.txCount = 0;
            e.rxCount = 0;
        }
        numEndpoints = 0;
        frnum = 0;
        usbCmd = 1; // RS=1 (Run)
        usbSts = 0;
        sofMod = 64;
        tdsProcessed = 0;
        tdsCompleted = 0;
        iocCount = 0;
        nakCount = 0;
        crc5Ok = 0;
        crc16Ok = 0;
        bitstuffDetected = 0;
        stuffedBitsTotal = 0;
        noiseSeed = seed;
    }

    uint nextRand() nothrow @nogc {
        uint x = noiseSeed;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        noiseSeed = x;
        return x;
    }

    pragma(inline, true)
    uint qhPtr(uint idx) const nothrow @nogc {
        return (QH_BASE + idx * 16u) | LINK_QH;
    }

    pragma(inline, true)
    uint tdPtr(uint idx, bool depth) const nothrow @nogc {
        return (TD_BASE + idx * 16u) | (depth ? LINK_DEPTH : 0u);
    }

    int findEndpoint(ubyte dev, ubyte ep) nothrow @nogc {
        foreach (i; 0 .. numEndpoints) {
            if (endpoints[i].devAddr == dev && endpoints[i].epNum == ep) {
                return cast(int)i;
            }
        }
        return -1;
    }

    // Execute a single USB transaction over simulated NRZI wire with CRC5/CRC16 & C_ERR retries
    bool executeTd(uint tdIdx) nothrow @nogc {
        TransferDescriptor* td = &tds[tdIdx];
        if ((td.ctrlStatus & TD_ACTIVE) == 0) return false;

        tdsProcessed++;
        uint token = td.token;
        ubyte pid = cast(ubyte)(token & 0xFFu);
        ubyte dev = cast(ubyte)((token >> 8) & 0x7Fu);
        ubyte ep  = cast(ubyte)((token >> 15) & 0xFu);
        ubyte dToggle = cast(ubyte)((token >> 19) & 1u);
        uint maxLen = tdMaxLen(token);
        bool isIso = (td.ctrlStatus & TD_ISO) != 0;

        // Build 3-byte USB token packet: [PID, (ADDR|ENDP_lo), (ENDP_hi|CRC5)]
        uint addrEndp = (cast(uint)dev & 0x7Fu) | ((cast(uint)ep & 0xFu) << 7);
        ubyte crc5 = usbCrc5(addrEndp);
        uint token16 = addrEndp | (cast(uint)crc5 << 11);
        if (!usbVerifyCrc5(token16)) {
            td.ctrlStatus |= TD_CRC_TIMEOUT;
            return false;
        }
        crc5Ok++;

        int epIdx = findEndpoint(dev, ep);
        if (epIdx < 0) {
            // No device responding -> timeout / C_ERR decrement
            decrementError(td, TD_CRC_TIMEOUT);
            return false;
        }
        UsbEndpoint* devEp = &endpoints[epIdx];

        // Simulated transient NAK (non-ISO)
        if (!isIso && devEp.nakPattern != 0) {
            uint r = nextRand();
            if ((r & devEp.nakPattern) == 0) {
                td.ctrlStatus |= TD_NAK_RCVD;
                nakCount++;
                return false; // Remain Active for retry on next pass/frame
            }
        }

        // Data packet construction + NRZI bit-stuffing + CRC16 verification
        ubyte[128] pktBuf;
        ubyte[1280] nrziBuf;
        ubyte[128] rxBuf;
        uint payloadLen = maxLen;
        if (payloadLen > 64) payloadLen = 64;

        ubyte dataPid = dToggle ? PID_DATA1 : PID_DATA0;
        pktBuf[0] = dataPid;

        if (pid == PID_SETUP || pid == PID_OUT) {
            uint bufAddr = td.bufferPtr & (DMA_RAM_BYTES - 1u);
            foreach (i; 0 .. payloadLen) {
                pktBuf[1 + i] = dmaRam[(bufAddr + i) & (DMA_RAM_BYTES - 1u)];
            }
            ushort c16 = usbCrc16(&pktBuf[1], payloadLen);
            pktBuf[1 + payloadLen] = cast(ubyte)(c16 & 0xFFu);
            pktBuf[2 + payloadLen] = cast(ubyte)((c16 >> 8) & 0xFFu);

            uint nBits = nrziBitStuffEncode(pktBuf.ptr, payloadLen + 3u, nrziBuf.ptr, 1280u);

            // Inject deterministic rare wire bit-flip on ~1/64 transactions to test C_ERR & bitstuff recovery
            uint noise = nextRand();
            if (!isIso && (noise & 63u) == 13u && nBits > 24) {
                uint flipBit = 16u + (noise >> 8) % (nBits - 20u);
                nrziBuf[flipBit] ^= 1;
            }

            bool bErr = false;
            uint stuffed = 0;
            uint decBytes = nrziBitStuffDecode(nrziBuf.ptr, nBits, rxBuf.ptr, 128u, bErr, stuffed);
            stuffedBitsTotal += stuffed;
            if (bErr) {
                bitstuffDetected++;
                decrementError(td, TD_BITSTUFF_ERR);
                return false;
            }
            if (decBytes < payloadLen + 3u || !usbVerifyCrc16(&rxBuf[1], payloadLen + 2u)) {
                decrementError(td, TD_CRC_TIMEOUT);
                return false;
            }
            crc16Ok++;
            devEp.rxCount += payloadLen;
            devEp.cursor = (devEp.cursor + payloadLen) & 0xFFFFu;
        } else if (pid == PID_IN) {
            // Device sends response bytes (with short packet on bulk tail)
            uint sendLen = payloadLen;
            if (devEp.kind == 2 && ((devEp.txCount + payloadLen) % 192u) > 160u && payloadLen > 12u) {
                sendLen = payloadLen - 7u;
            }
            foreach (i; 0 .. sendLen) {
                pktBuf[1 + i] = cast(ubyte)(((devEp.cursor + i) * 37u + devEp.devAddr * 13u + frnum) & 0xFFu);
            }
            ushort c16 = usbCrc16(&pktBuf[1], sendLen);
            pktBuf[1 + sendLen] = cast(ubyte)(c16 & 0xFFu);
            pktBuf[2 + sendLen] = cast(ubyte)((c16 >> 8) & 0xFFu);

            uint nBits = nrziBitStuffEncode(pktBuf.ptr, sendLen + 3u, nrziBuf.ptr, 1280u);
            bool bErr = false;
            uint stuffed = 0;
            uint decBytes = nrziBitStuffDecode(nrziBuf.ptr, nBits, rxBuf.ptr, 128u, bErr, stuffed);
            stuffedBitsTotal += stuffed;
            if (bErr) {
                bitstuffDetected++;
                decrementError(td, TD_BITSTUFF_ERR);
                return false;
            }
            if (decBytes < sendLen + 3u || !usbVerifyCrc16(&rxBuf[1], sendLen + 2u)) {
                decrementError(td, TD_CRC_TIMEOUT);
                return false;
            }
            crc16Ok++;
            uint bufAddr = td.bufferPtr & (DMA_RAM_BYTES - 1u);
            foreach (i; 0 .. sendLen) {
                dmaRam[(bufAddr + i) & (DMA_RAM_BYTES - 1u)] = rxBuf[1 + i];
            }
            devEp.txCount += sendLen;
            devEp.cursor = (devEp.cursor + sendLen) & 0xFFFFu;
            payloadLen = sendLen;
        }

        // Complete TD
        td.ctrlStatus = (td.ctrlStatus & ~(TD_ACTIVE | TD_ACTLEN_MASK | TD_NAK_RCVD))
                      | encodeActLen(payloadLen);
        tdsCompleted++;
        if ((td.ctrlStatus & TD_IOC) != 0) {
            iocCount++;
            usbSts |= 1u;
        }
        return true;
    }

    void decrementError(TransferDescriptor* td, uint errFlag) nothrow @nogc {
        uint cerr = (td.ctrlStatus & TD_CERR_MASK) >> TD_CERR_SHIFT;
        if (cerr == 0) {
            // Permanent failure when C_ERR == 0 (or exhausted)
            td.ctrlStatus = (td.ctrlStatus & ~TD_ACTIVE) | errFlag | TD_STALLED;
        } else {
            cerr--;
            td.ctrlStatus = (td.ctrlStatus & ~TD_CERR_MASK) | (cerr << TD_CERR_SHIFT) | errFlag;
            if (cerr == 0) {
                td.ctrlStatus &= ~TD_ACTIVE;
            }
        }
    }

    // Walk a single 1ms UHCI frame list entry (breadth/depth QH/TD traversal)
    void stepFrame() nothrow @nogc {
        uint link = frameList[frnum & (FRAME_COUNT - 1u)];
        uint guard = 0;

        // Stack for QH horizontal return links when descending vertical element chains
        uint[16] qhStack;
        int sp = 0;

        while ((link & LINK_TERMINATE) == 0 && guard < 256u) {
            guard++;
            uint phys = link & LINK_ADDR_MASK;

            if ((link & LINK_QH) != 0) {
                if (phys < QH_BASE || phys >= QH_BASE + MAX_QHS * 16u) break;
                uint qIdx = (phys - QH_BASE) >> 4;
                QueueHead* qh = &qhs[qIdx];

                uint elem = qh.elementLink;
                if ((elem & LINK_TERMINATE) == 0) {
                    if (sp < 16) {
                        qhStack[sp++] = qh.headLink;
                    }
                    link = elem;
                    // Execute vertical chain of TDs under this QH
                    uint innerGuard = 0;
                    while ((link & LINK_TERMINATE) == 0 && (link & LINK_QH) == 0 && innerGuard < 64u) {
                        innerGuard++;
                        uint tPhys = link & LINK_ADDR_MASK;
                        if (tPhys < TD_BASE || tPhys >= TD_BASE + MAX_TDS * 16u) break;
                        uint tIdx = (tPhys - TD_BASE) >> 4;
                        bool completed = executeTd(tIdx);
                        uint nextTd = tds[tIdx].linkPtr;
                        if (completed) {
                            qh.elementLink = nextTd;
                            if ((nextTd & LINK_DEPTH) != 0) {
                                // Depth-first: keep descending immediately
                                link = nextTd;
                                continue;
                            }
                        }
                        // Breadth-first or stalled/NAK: advance horizontally to next QH
                        break;
                    }
                    if (sp > 0) {
                        link = qhStack[--sp];
                    } else {
                        link = qh.headLink;
                    }
                } else {
                    link = qh.headLink;
                }
            } else {
                // Direct Isochronous TD in frame list
                if (phys < TD_BASE || phys >= TD_BASE + MAX_TDS * 16u) break;
                uint tIdx = (phys - TD_BASE) >> 4;
                executeTd(tIdx);
                link = tds[tIdx].linkPtr;
            }
        }

        frnum = (frnum + 1u) & 0x7FFu;
    }
}
