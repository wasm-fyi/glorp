module sip_parser;

import simd_scan;

@nogc nothrow:

enum SipMethod : ubyte {
    UNKNOWN = 0,
    INVITE = 1,
    ACK = 2,
    BYE = 3,
    CANCEL = 4,
    OPTIONS = 5,
    UPDATE = 6,
    PRACK = 7,
}

struct SipMessage {
    bool isRequest;
    SipMethod method;
    ushort statusCode;
    StrSlice requestUri;
    StrSlice callId;
    StrSlice fromTag;
    StrSlice toTag;
    StrSlice viaBranch;
    StrSlice contact;
    StrSlice contentType;
    uint cseqNum;
    SipMethod cseqMethod;
    uint maxForwards;
    uint contentLength;
    bool hasContentLength;
    const(ubyte)* bodyPtr;
    uint bodyLen;
    uint viaCount;
}

private SipMethod parseMethod(StrSlice s) {
    if (eqCaseLit(s, "INVITE".ptr, 6)) return SipMethod.INVITE;
    if (eqCaseLit(s, "ACK".ptr, 3)) return SipMethod.ACK;
    if (eqCaseLit(s, "BYE".ptr, 3)) return SipMethod.BYE;
    if (eqCaseLit(s, "CANCEL".ptr, 6)) return SipMethod.CANCEL;
    if (eqCaseLit(s, "OPTIONS".ptr, 7)) return SipMethod.OPTIONS;
    if (eqCaseLit(s, "UPDATE".ptr, 6)) return SipMethod.UPDATE;
    if (eqCaseLit(s, "PRACK".ptr, 5)) return SipMethod.PRACK;
    return SipMethod.UNKNOWN;
}

private StrSlice extractParam(StrSlice hdrVal, const(char)* paramEq, uint plen) {
    // Search for ;param=value (case-insensitive)
    uint pos = 0;
    while (pos < hdrVal.len) {
        int semi = simdFindByte(hdrVal.ptr + pos, hdrVal.len - pos, ';');
        uint segStart = (semi >= 0) ? (pos + cast(uint)semi + 1) : pos;
        if (semi < 0 && pos > 0) break;
        int nextSemi = (segStart < hdrVal.len) ? simdFindByte(hdrVal.ptr + segStart, hdrVal.len - segStart, ';') : -1;
        uint segEnd = (nextSemi >= 0) ? (segStart + cast(uint)nextSemi) : hdrVal.len;

        StrSlice seg = trimWs(StrSlice(hdrVal.ptr + segStart, segEnd - segStart));
        if (startsWithCase(seg, paramEq, plen)) {
            StrSlice pv = StrSlice(seg.ptr + plen, seg.len - plen);
            // Strip any trailing '>' or whitespace
            while (pv.len > 0 && (pv.ptr[pv.len - 1] == '>' || pv.ptr[pv.len - 1] == ' ')) {
                pv.len--;
            }
            return pv;
        }
        if (semi < 0) break;
        pos = segEnd;
    }
    return StrSlice(null, 0);
}

private void applyHeader(SipMessage* msg, StrSlice name, StrSlice val) {
    if (eqCaseLit(name, "via".ptr, 3) || eqCaseLit(name, "v".ptr, 1)) {
        msg.viaCount++;
        if (msg.viaBranch.len == 0) {
            msg.viaBranch = extractParam(val, "branch=".ptr, 7);
        }
    } else if (eqCaseLit(name, "from".ptr, 4) || eqCaseLit(name, "f".ptr, 1)) {
        msg.fromTag = extractParam(val, "tag=".ptr, 4);
    } else if (eqCaseLit(name, "to".ptr, 2) || eqCaseLit(name, "t".ptr, 1)) {
        msg.toTag = extractParam(val, "tag=".ptr, 4);
    } else if (eqCaseLit(name, "call-id".ptr, 7) || eqCaseLit(name, "i".ptr, 1)) {
        msg.callId = trimWs(val);
    } else if (eqCaseLit(name, "contact".ptr, 7) || eqCaseLit(name, "m".ptr, 1)) {
        msg.contact = trimWs(val);
    } else if (eqCaseLit(name, "content-type".ptr, 12) || eqCaseLit(name, "c".ptr, 1)) {
        msg.contentType = trimWs(val);
    } else if (eqCaseLit(name, "content-length".ptr, 14) || eqCaseLit(name, "l".ptr, 1)) {
        bool ok;
        msg.contentLength = parseUint(trimWs(val), ok);
        msg.hasContentLength = ok;
    } else if (eqCaseLit(name, "max-forwards".ptr, 12)) {
        bool ok;
        msg.maxForwards = parseUint(trimWs(val), ok);
    } else if (eqCaseLit(name, "cseq".ptr, 4)) {
        StrSlice t = trimWs(val);
        int sp = simdFindByte(t.ptr, t.len, ' ');
        if (sp > 0) {
            bool ok;
            msg.cseqNum = parseUint(StrSlice(t.ptr, cast(uint)sp), ok);
            msg.cseqMethod = parseMethod(trimWs(StrSlice(t.ptr + sp + 1, t.len - cast(uint)sp - 1)));
        }
    }
}

bool parseSipMessage(const(ubyte)* buf, uint len, SipMessage* msg, out uint consumed) {
    consumed = 0;
    *msg = SipMessage.init;
    int hdrEndInt = simdFindHeaderEnd(buf, len);
    if (hdrEndInt < 0) return false;
    uint hdrEnd = cast(uint)hdrEndInt;

    // Parse start-line
    int cr = simdFindByte(buf, hdrEnd, '\r');
    if (cr <= 0) return false;
    StrSlice startLine = StrSlice(buf, cast(uint)cr);

    if (startsWithCase(startLine, "SIP/2.0 ".ptr, 8)) {
        msg.isRequest = false;
        StrSlice after = StrSlice(startLine.ptr + 8, startLine.len - 8);
        int sp = simdFindByte(after.ptr, after.len, ' ');
        StrSlice codeTok = (sp > 0) ? StrSlice(after.ptr, cast(uint)sp) : after;
        bool ok;
        msg.statusCode = cast(ushort)parseUint(codeTok, ok);
        if (!ok) return false;
    } else {
        msg.isRequest = true;
        int sp1 = simdFindByte(startLine.ptr, startLine.len, ' ');
        if (sp1 <= 0) return false;
        msg.method = parseMethod(StrSlice(startLine.ptr, cast(uint)sp1));
        StrSlice rest = StrSlice(startLine.ptr + sp1 + 1, startLine.len - cast(uint)sp1 - 1);
        int sp2 = simdFindByte(rest.ptr, rest.len, ' ');
        if (sp2 <= 0) return false;
        msg.requestUri = StrSlice(rest.ptr, cast(uint)sp2);
    }

    // Parse headers with RFC 3261 line-folding support
    ubyte[512] foldBuf = void;
    uint pos = cast(uint)cr + 2;
    StrSlice curName = StrSlice(null, 0);
    uint foldLen = 0;

    void flushHeader() {
        if (curName.len > 0) {
            applyHeader(msg, curName, StrSlice(foldBuf.ptr, foldLen));
            curName = StrSlice(null, 0);
            foldLen = 0;
        }
    }

    while (pos < hdrEnd - 2) {
        int lcr = simdFindByte(buf + pos, hdrEnd - pos, '\r');
        uint lineEnd = (lcr >= 0) ? (pos + cast(uint)lcr) : hdrEnd;
        uint lineLen = lineEnd - pos;
        const(ubyte)* line = buf + pos;
        pos = (lcr >= 0) ? (lineEnd + 2) : hdrEnd;
        if (lineLen == 0) break;

        if (line[0] == ' ' || line[0] == '\t') {
            // Folded continuation line
            StrSlice cont = trimWs(StrSlice(line, lineLen));
            if (curName.len > 0 && foldLen + 1 + cont.len <= 512) {
                if (foldLen > 0) foldBuf[foldLen++] = ' ';
                foreach (k; 0 .. cont.len) foldBuf[foldLen++] = cont.ptr[k];
            }
        } else {
            flushHeader();
            int colon = simdFindByte(line, lineLen, ':');
            if (colon > 0) {
                curName = trimWs(StrSlice(line, cast(uint)colon));
                StrSlice val = trimWs(StrSlice(line + colon + 1, lineLen - cast(uint)colon - 1));
                foldLen = (val.len <= 512) ? val.len : 512;
                foreach (k; 0 .. foldLen) foldBuf[k] = val.ptr[k];
            }
        }
    }
    flushHeader();

    uint bodyAvail = len - hdrEnd;
    uint bodyWant = msg.hasContentLength ? msg.contentLength : 0;
    if (bodyWant > bodyAvail) return false;
    msg.bodyPtr = buf + hdrEnd;
    msg.bodyLen = bodyWant;
    consumed = hdrEnd + bodyWant;
    return true;
}
