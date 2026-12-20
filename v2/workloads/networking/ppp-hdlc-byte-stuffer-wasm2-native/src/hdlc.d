module hdlc;

import fcs16;

extern(C) @nogc nothrow:

enum ubyte HDLC_FLAG   = 0x7E;
enum ubyte HDLC_ESCAPE = 0x7D;
enum ubyte HDLC_XOR    = 0x20;
enum ubyte HDLC_ADDR   = 0xFF;
enum ubyte HDLC_CTRL   = 0x03;

enum uint MAX_FRAME_BYTES = 2048;

enum RxState : int {
    SYNC_SEARCH = 0,
    IN_FRAME    = 1,
    ESCAPE_NEXT = 2,
}

struct DecodedPppFrame {
    ushort protocol;
    uint   payloadLen;
    bool   hadAcfc;
    bool   hadPfc;
}

struct HdlcTx {
    uint accm;
    bool acfc;
    bool pfc;
    uint bytesWritten;
    uint escapeCount;
}

struct HdlcRx {
    RxState state;
    uint    accm;
    ushort  fcs;
    uint    bufLen;
    uint    goodFrames;
    uint    badFcsFrames;
    uint    abortedFrames;
    uint    droppedCtrlBytes;
    ubyte[MAX_FRAME_BYTES] buf;
}

private void emitEscaped(ubyte b, uint accm, ubyte* dst, ref uint pos, uint maxLen, ref uint escCnt) {
    bool needEscape = (b == HDLC_FLAG) || (b == HDLC_ESCAPE) ||
                      (b < 0x20 && ((accm >> b) & 1u) != 0);
    if (needEscape) {
        if (pos + 2 <= maxLen) {
            dst[pos++] = HDLC_ESCAPE;
            dst[pos++] = cast(ubyte)(b ^ HDLC_XOR);
        }
        escCnt++;
    } else {
        if (pos + 1 <= maxLen) {
            dst[pos++] = b;
        }
    }
}

uint hdlcEncodeFrame(
    ref HdlcTx tx,
    ushort protocol,
    const ubyte* payload,
    uint payloadLen,
    ubyte* outBuf,
    uint outCap,
    bool emitLeadingFlag
) {
    uint pos = 0;
    if (emitLeadingFlag && pos < outCap) {
        outBuf[pos++] = HDLC_FLAG;
    }

    ushort fcs = PPP_INIT_FCS16;

    // Address + Control (0xFF, 0x03) unless ACFC is enabled for non-LCP frames
    if (!tx.acfc || protocol == 0xC021) {
        fcs = pppFcs16Byte(fcs, HDLC_ADDR);
        emitEscaped(HDLC_ADDR, tx.accm, outBuf, pos, outCap, tx.escapeCount);
        fcs = pppFcs16Byte(fcs, HDLC_CTRL);
        emitEscaped(HDLC_CTRL, tx.accm, outBuf, pos, outCap, tx.escapeCount);
    }

    // Protocol (1-byte compressed if PFC && high byte == 0x00 && low byte is odd)
    if (tx.pfc && (protocol >> 8) == 0 && (protocol & 1) != 0 && protocol != 0xC021) {
        ubyte pLo = cast(ubyte)(protocol & 0xFF);
        fcs = pppFcs16Byte(fcs, pLo);
        emitEscaped(pLo, tx.accm, outBuf, pos, outCap, tx.escapeCount);
    } else {
        ubyte pHi = cast(ubyte)(protocol >> 8);
        ubyte pLo = cast(ubyte)(protocol & 0xFF);
        fcs = pppFcs16Byte(fcs, pHi);
        emitEscaped(pHi, tx.accm, outBuf, pos, outCap, tx.escapeCount);
        fcs = pppFcs16Byte(fcs, pLo);
        emitEscaped(pLo, tx.accm, outBuf, pos, outCap, tx.escapeCount);
    }

    for (uint i = 0; i < payloadLen; i++) {
        ubyte b = payload[i];
        fcs = pppFcs16Byte(fcs, b);
        emitEscaped(b, tx.accm, outBuf, pos, outCap, tx.escapeCount);
    }

    // Append FCS-16 (complemented, LSB first)
    ushort finalFcs = cast(ushort)(fcs ^ 0xFFFF);
    ubyte fcsLo = cast(ubyte)(finalFcs & 0xFF);
    ubyte fcsHi = cast(ubyte)(finalFcs >> 8);
    emitEscaped(fcsLo, tx.accm, outBuf, pos, outCap, tx.escapeCount);
    emitEscaped(fcsHi, tx.accm, outBuf, pos, outCap, tx.escapeCount);

    if (pos < outCap) {
        outBuf[pos++] = HDLC_FLAG;
    }
    tx.bytesWritten += pos;
    return pos;
}

void hdlcRxInit(ref HdlcRx rx, uint accm) {
    rx.state = RxState.SYNC_SEARCH;
    rx.accm = accm;
    rx.fcs = PPP_INIT_FCS16;
    rx.bufLen = 0;
    rx.goodFrames = 0;
    rx.badFcsFrames = 0;
    rx.abortedFrames = 0;
    rx.droppedCtrlBytes = 0;
}

/// Feed one wire byte to the HDLC RX FSM; returns true when a valid PPP frame is decoded into `outFrame`.
bool hdlcRxFeedByte(ref HdlcRx rx, ubyte b, ref DecodedPppFrame outFrame, ubyte* outPayload) {
    if (b == HDLC_FLAG) {
        if (rx.state == RxState.ESCAPE_NEXT) {
            // 0x7D 0x7E is an HDLC frame abort sequence (RFC 1662 §4.2)
            rx.abortedFrames++;
            rx.state = RxState.IN_FRAME;
            rx.fcs = PPP_INIT_FCS16;
            rx.bufLen = 0;
            return false;
        }
        if (rx.state == RxState.SYNC_SEARCH) {
            rx.state = RxState.IN_FRAME;
            rx.fcs = PPP_INIT_FCS16;
            rx.bufLen = 0;
            return false;
        }
        // End of frame (empty back-to-back flag ignored)
        uint len = rx.bufLen;
        ushort fcs = rx.fcs;
        rx.fcs = PPP_INIT_FCS16;
        rx.bufLen = 0;
        rx.state = RxState.IN_FRAME;

        if (len == 0) {
            return false;
        }
        if (len < 4 || fcs != PPP_GOOD_FCS16) {
            rx.badFcsFrames++;
            return false;
        }

        // Strip 2-byte FCS and parse optional Address/Control + Protocol
        uint frameLen = len - 2;
        uint off = 0;
        bool acfc = true;
        if (frameLen >= 2 && rx.buf[0] == HDLC_ADDR && rx.buf[1] == HDLC_CTRL) {
            off = 2;
            acfc = false;
        }
        if (off >= frameLen) {
            rx.badFcsFrames++;
            return false;
        }
        ushort proto = 0;
        bool pfc = false;
        if ((rx.buf[off] & 1) != 0) {
            proto = rx.buf[off];
            off++;
            pfc = true;
        } else {
            if (off + 2 > frameLen) {
                rx.badFcsFrames++;
                return false;
            }
            proto = cast(ushort)((cast(ushort)rx.buf[off] << 8) | rx.buf[off + 1]);
            off += 2;
        }

        uint payLen = frameLen - off;
        for (uint i = 0; i < payLen; i++) {
            outPayload[i] = rx.buf[off + i];
        }
        outFrame.protocol = proto;
        outFrame.payloadLen = payLen;
        outFrame.hadAcfc = acfc;
        outFrame.hadPfc = pfc;
        rx.goodFrames++;
        return true;
    }

    if (rx.state == RxState.SYNC_SEARCH) {
        return false;
    }

    // RFC 1662 §4.2: Receiver discards unescaped control characters flagged in RX ACCM
    if (b < 0x20 && ((rx.accm >> b) & 1u) != 0) {
        rx.droppedCtrlBytes++;
        return false;
    }

    if (rx.state == RxState.ESCAPE_NEXT) {
        rx.state = RxState.IN_FRAME;
        b ^= HDLC_XOR;
    } else if (b == HDLC_ESCAPE) {
        rx.state = RxState.ESCAPE_NEXT;
        return false;
    }

    if (rx.bufLen < MAX_FRAME_BYTES) {
        rx.buf[rx.bufLen++] = b;
        rx.fcs = pppFcs16Byte(rx.fcs, b);
    } else {
        // Overflow: drop frame and resync
        rx.badFcsFrames++;
        rx.bufLen = 0;
        rx.fcs = PPP_INIT_FCS16;
        rx.state = RxState.SYNC_SEARCH;
    }
    return false;
}
