module packet;

import lenenc;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const void* src, size_t n);

enum MYSQL_MAX_PACKET_LEN = 0xFFFFFFu; // 16MB - 1
enum REASM_BUF_CAP = 65536u;

struct PacketHeader {
    uint payloadLen;
    ubyte seqId;
}

bool decodePacketHeader(const(ubyte)* buf, size_t avail, PacketHeader* hdr) {
    if (avail < 4) return false;
    hdr.payloadLen = cast(uint)buf[0] |
                     (cast(uint)buf[1] << 8) |
                     (cast(uint)buf[2] << 16);
    hdr.seqId = buf[3];
    return true;
}

void encodePacketHeader(ubyte* dst, uint payloadLen, ubyte seqId) {
    writeU24LE(dst, payloadLen);
    dst[3] = seqId;
}

struct SequenceReassembler {
    ubyte[REASM_BUF_CAP] buf;
    size_t len;
    ubyte expectedSeq;
    uint splitThreshold; // Simulated 16MB frame split boundary (e.g. 0xFFFFFF in prod, configurable for testing)
    uint packetsAssembled;
    uint fragmentsMerged;
    bool seqError;
}

void reasmInit(SequenceReassembler* r, uint splitThreshold) {
    r.len = 0;
    r.expectedSeq = 0;
    r.splitThreshold = splitThreshold;
    r.packetsAssembled = 0;
    r.fragmentsMerged = 0;
    r.seqError = false;
}

// Consumes one logical MySQL message (possibly spanning multiple split packets) from wire.
bool reasmReadMessage(SequenceReassembler* r, const(ubyte)* wire, size_t wireLen, size_t* wirePos, ubyte* outSeqStart) {
    r.len = 0;
    bool first = true;
    while (*wirePos + 4 <= wireLen) {
        PacketHeader hdr;
        decodePacketHeader(wire + *wirePos, wireLen - *wirePos, &hdr);
        *wirePos += 4;
        if (*wirePos + hdr.payloadLen > wireLen) {
            r.seqError = true;
            return false;
        }
        if (first) {
            *outSeqStart = hdr.seqId;
            r.expectedSeq = cast(ubyte)(hdr.seqId + 1);
            first = false;
        } else {
            if (hdr.seqId != r.expectedSeq) {
                r.seqError = true;
                return false;
            }
            r.expectedSeq = cast(ubyte)(hdr.seqId + 1);
            r.fragmentsMerged += 1;
        }

        if (r.len + hdr.payloadLen > REASM_BUF_CAP) {
            r.seqError = true;
            return false;
        }
        if (hdr.payloadLen > 0) {
            memcpy(r.buf.ptr + r.len, wire + *wirePos, hdr.payloadLen);
            r.len += hdr.payloadLen;
            *wirePos += hdr.payloadLen;
        }

        if (hdr.payloadLen < r.splitThreshold) {
            r.packetsAssembled += 1;
            return true;
        }
    }
    return false;
}

struct OkPacket {
    ulong affectedRows;
    ulong lastInsertId;
    ushort statusFlags;
    ushort warnings;
}

struct ErrPacket {
    ushort errorCode;
    char[5] sqlState;
    size_t msgLen;
}

bool parseOkPacket(const(ubyte)* payload, size_t len, uint caps, OkPacket* outOk) {
    Cursor c = Cursor(payload, len, 0);
    if (!c.has(1)) return false;
    ubyte hdr = c.readU8();
    if (hdr != 0x00 && hdr != 0xFE) return false;
    bool isNull = false;
    if (!c.readLenEncInt(&outOk.affectedRows, &isNull)) return false;
    if (!c.readLenEncInt(&outOk.lastInsertId, &isNull)) return false;
    if ((caps & MysqlCap.PROTOCOL_41) != 0) {
        if (!c.has(4)) return false;
        outOk.statusFlags = c.readU16();
        outOk.warnings = c.readU16();
    }
    return true;
}

bool parseErrPacket(const(ubyte)* payload, size_t len, uint caps, ErrPacket* outErr) {
    Cursor c = Cursor(payload, len, 0);
    if (!c.has(3)) return false;
    if (c.readU8() != 0xFF) return false;
    outErr.errorCode = c.readU16();
    if ((caps & MysqlCap.PROTOCOL_41) != 0 && c.has(6) && c.ptr[c.pos] == '#') {
        c.readU8();
        for (size_t i = 0; i < 5; ++i) {
            outErr.sqlState[i] = cast(char)c.readU8();
        }
    }
    outErr.msgLen = c.len - c.pos;
    return true;
}

struct HandshakeV10 {
    ubyte protocolVer;
    uint connId;
    uint capabilityFlags;
    ubyte charset;
    ushort statusFlags;
    ubyte authPluginLen;
}

bool parseHandshakeV10(const(ubyte)* payload, size_t len, HandshakeV10* outHs) {
    Cursor c = Cursor(payload, len, 0);
    if (!c.has(1)) return false;
    outHs.protocolVer = c.readU8();
    const(ubyte)* verPtr = null;
    size_t verLen = 0;
    if (!c.readNulStr(&verPtr, &verLen)) return false;
    if (!c.has(15)) return false;
    outHs.connId = c.readU32();
    c.pos += 8; // auth-plugin-data-part-1
    c.pos += 1; // filler
    uint capLo = c.readU16();
    outHs.charset = c.readU8();
    outHs.statusFlags = c.readU16();
    uint capHi = c.readU16();
    outHs.capabilityFlags = capLo | (capHi << 16);
    outHs.authPluginLen = c.readU8();
    return true;
}
