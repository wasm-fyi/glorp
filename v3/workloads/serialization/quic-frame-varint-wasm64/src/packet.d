module packet;

import varint;
import frames;

@nogc nothrow:

struct QuicPacketHeader {
    bool isLong;
    ubyte packetType; // Long: 0=Initial, 1=0RTT, 2=Handshake, 3=Retry
    uint version_;
    ubyte dcidLen;
    ubyte[20] dcid;
    ubyte scidLen;
    ubyte[20] scid;
    ubyte pnLen; // 1..4
    uint truncatedPn;
    ulong payloadLen; // for long header
    size_t headerSize;
}

int writeShortPacket(
    ubyte* dst, size_t cap,
    const(ubyte)* dcid, ubyte dcidLen,
    ulong fullPn, ulong largestAcked,
    const(ubyte)* payload, size_t payloadLen
) {
    ubyte pnLen = choosePacketNumberLen(fullPn, largestAcked);
    size_t totalHdr = 1 + dcidLen + pnLen;
    if (totalHdr + payloadLen > cap) return -1;

    // 1-Header byte: FixedBit(0x40) | Spin(0x20) | Reserved(0) | KeyPhase(0) | PNLen-1
    dst[0] = cast(ubyte)(0x40 | (pnLen - 1));
    memcpy(dst + 1, dcid, dcidLen);
    size_t pnOff = 1 + dcidLen;
    for (ubyte i = 0; i < pnLen; i++) {
        ubyte shift = cast(ubyte)((pnLen - 1 - i) * 8);
        dst[pnOff + i] = cast(ubyte)((fullPn >> shift) & 0xFF);
    }
    memcpy(dst + totalHdr, payload, payloadLen);
    return cast(int)(totalHdr + payloadLen);
}

int writeLongPacket(
    ubyte* dst, size_t cap,
    ubyte pktType, uint quicVersion,
    const(ubyte)* dcid, ubyte dcidLen,
    const(ubyte)* scid, ubyte scidLen,
    ulong fullPn, ulong largestAcked,
    const(ubyte)* payload, size_t payloadLen
) {
    ubyte pnLen = choosePacketNumberLen(fullPn, largestAcked);
    ulong lenFieldVal = cast(ulong)pnLen + cast(ulong)payloadLen;
    ubyte lenVarBytes = quicVarintLen(lenFieldVal);

    // Header: 1 byte + 4 version + 1 dcidLen + dcid + 1 scidLen + scid + (Initial token len=0 varint) + lenVarBytes + pnLen
    size_t extraToken = (pktType == 0) ? 1 : 0;
    size_t totalHdr = 7 + dcidLen + scidLen + extraToken + lenVarBytes + pnLen;
    if (totalHdr + payloadLen > cap) return -1;

    size_t pos = 0;
    dst[pos++] = cast(ubyte)(0x80 | 0x40 | ((pktType & 3) << 4) | (pnLen - 1));
    dst[pos++] = cast(ubyte)(quicVersion >> 24);
    dst[pos++] = cast(ubyte)((quicVersion >> 16) & 0xFF);
    dst[pos++] = cast(ubyte)((quicVersion >> 8) & 0xFF);
    dst[pos++] = cast(ubyte)(quicVersion & 0xFF);
    dst[pos++] = dcidLen;
    memcpy(dst + pos, dcid, dcidLen); pos += dcidLen;
    dst[pos++] = scidLen;
    memcpy(dst + pos, scid, scidLen); pos += scidLen;
    if (pktType == 0) {
        dst[pos++] = 0; // token length = 0
    }
    int lv = encodeQuicVarint(dst + pos, cap - pos, lenFieldVal);
    if (lv <= 0) return -1;
    pos += cast(size_t)lv;

    for (ubyte i = 0; i < pnLen; i++) {
        ubyte shift = cast(ubyte)((pnLen - 1 - i) * 8);
        dst[pos++] = cast(ubyte)((fullPn >> shift) & 0xFF);
    }
    memcpy(dst + pos, payload, payloadLen);
    return cast(int)(pos + payloadLen);
}

bool parsePacketHeader(
    const(ubyte)* src, size_t len,
    ubyte shortDcidLen,
    QuicPacketHeader* outHdr,
    size_t* outPacketTotalLen
) {
    if (len < 2) return false;
    memset(outHdr, 0, QuicPacketHeader.sizeof);
    ubyte first = src[0];
    if ((first & 0x40) == 0) return false; // Fixed bit must be 1

    if ((first & 0x80) != 0) {
        // Long header
        outHdr.isLong = true;
        outHdr.packetType = (first >> 4) & 3;
        outHdr.pnLen = cast(ubyte)((first & 3) + 1);
        if (len < 7) return false;
        outHdr.version_ = (cast(uint)src[1] << 24) | (cast(uint)src[2] << 16) |
                          (cast(uint)src[3] << 8) | cast(uint)src[4];
        size_t pos = 5;
        ubyte dlen = src[pos++];
        if (dlen > 20 || pos + dlen >= len) return false;
        outHdr.dcidLen = dlen;
        memcpy(outHdr.dcid.ptr, src + pos, dlen); pos += dlen;

        ubyte slen = src[pos++];
        if (slen > 20 || pos + slen >= len) return false;
        outHdr.scidLen = slen;
        memcpy(outHdr.scid.ptr, src + pos, slen); pos += slen;

        if (outHdr.packetType == 0) {
            ulong tokLen = 0;
            int tn = decodeQuicVarint(src + pos, len - pos, &tokLen);
            if (tn <= 0 || tokLen > len - (pos + tn)) return false;
            pos += cast(size_t)tn + cast(size_t)tokLen;
        }

        ulong lf = 0;
        int ln = decodeQuicVarint(src + pos, len - pos, &lf);
        if (ln <= 0) return false;
        pos += cast(size_t)ln;
        if (lf < outHdr.pnLen || pos + lf > len) return false;

        uint pn = 0;
        for (ubyte i = 0; i < outHdr.pnLen; i++) {
            pn = (pn << 8) | cast(uint)src[pos++];
        }
        outHdr.truncatedPn = pn;
        outHdr.payloadLen = lf - outHdr.pnLen;
        outHdr.headerSize = pos;
        *outPacketTotalLen = pos + cast(size_t)outHdr.payloadLen;
        return true;
    } else {
        // Short 1-RTT header
        outHdr.isLong = false;
        outHdr.pnLen = cast(ubyte)((first & 3) + 1);
        size_t pos = 1;
        if (pos + shortDcidLen + outHdr.pnLen > len) return false;
        outHdr.dcidLen = shortDcidLen;
        memcpy(outHdr.dcid.ptr, src + pos, shortDcidLen);
        pos += shortDcidLen;
        uint pn = 0;
        for (ubyte i = 0; i < outHdr.pnLen; i++) {
            pn = (pn << 8) | cast(uint)src[pos++];
        }
        outHdr.truncatedPn = pn;
        outHdr.payloadLen = len - pos;
        outHdr.headerSize = pos;
        *outPacketTotalLen = len;
        return true;
    }
}
