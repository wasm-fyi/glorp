module frames;

import varint;

@nogc nothrow:

enum ubyte FRAME_PADDING            = 0x00;
enum ubyte FRAME_PING               = 0x01;
enum ubyte FRAME_ACK                = 0x02;
enum ubyte FRAME_ACK_ECN            = 0x03;
enum ubyte FRAME_RESET_STREAM       = 0x04;
enum ubyte FRAME_STOP_SENDING       = 0x05;
enum ubyte FRAME_CRYPTO             = 0x06;
enum ubyte FRAME_NEW_TOKEN          = 0x07;
enum ubyte FRAME_STREAM_BASE        = 0x08; // 0x08..0x0F
enum ubyte FRAME_MAX_DATA           = 0x10;
enum ubyte FRAME_MAX_STREAM_DATA    = 0x11;
enum ubyte FRAME_MAX_STREAMS_BIDI   = 0x12;
enum ubyte FRAME_MAX_STREAMS_UNI    = 0x13;
enum ubyte FRAME_DATA_BLOCKED       = 0x14;
enum ubyte FRAME_STREAM_BLOCKED     = 0x15;
enum ubyte FRAME_NEW_CID            = 0x18;
enum ubyte FRAME_RETIRE_CID         = 0x19;
enum ubyte FRAME_PATH_CHALLENGE     = 0x1A;
enum ubyte FRAME_PATH_RESPONSE      = 0x1B;
enum ubyte FRAME_CONN_CLOSE_T       = 0x1C;
enum ubyte FRAME_CONN_CLOSE_A       = 0x1D;

enum size_t MAX_ACK_RANGES = 32;

struct AckGapRange {
    ulong gap;
    ulong ackRangeLen;
}

struct QuicFrame {
    ubyte frameType;
    uint paddingCount;

    // ACK / ACK_ECN
    ulong largestAcked;
    ulong ackDelay;
    uint extraRangeCount;
    ulong firstAckRange;
    AckGapRange[MAX_ACK_RANGES] extraRanges;
    ulong ect0;
    ulong ect1;
    ulong ecnCe;

    // STREAM / CRYPTO / RESET / STOP_SENDING / MAX_*
    ulong streamId;
    ulong offset;
    ulong errorCode;
    ulong maxVal;
    bool fin;
    bool hasLen;
    bool hasOff;
    const(ubyte)* data;
    size_t dataLen;

    // NEW_CONNECTION_ID / RETIRE_CONNECTION_ID
    ulong cidSeq;
    ulong retirePriorTo;
    ubyte cidLen;
    ubyte[20] cid;
    ubyte[16] resetToken;

    // PATH_CHALLENGE / PATH_RESPONSE
    ubyte[8] pathData;

    // CONNECTION_CLOSE
    ulong triggerFrameType;
}

struct FrameCursor {
    @nogc nothrow:
    ubyte* buf;
    size_t cap;
    size_t pos;
    bool err;

    void init(ubyte* b, size_t c) {
        buf = b;
        cap = c;
        pos = 0;
        err = false;
    }

    void putU8(ubyte v) {
        if (err || pos >= cap) { err = true; return; }
        buf[pos++] = v;
    }

    void putVarint(ulong v) {
        if (err) return;
        int n = encodeQuicVarint(buf + pos, cap - pos, v);
        if (n <= 0) { err = true; return; }
        pos += cast(size_t)n;
    }

    void putBytes(const(ubyte)* src, size_t n) {
        if (err || pos + n > cap) { err = true; return; }
        if (n > 0) {
            memcpy(buf + pos, src, n);
            pos += n;
        }
    }
}

bool encodeQuicFrame(FrameCursor* w, const(QuicFrame)* f) {
    if (w.err) return false;
    ubyte ft = f.frameType;

    if (ft == FRAME_PADDING) {
        uint cnt = f.paddingCount == 0 ? 1 : f.paddingCount;
        if (w.pos + cnt > w.cap) { w.err = true; return false; }
        memset(w.buf + w.pos, 0, cnt);
        w.pos += cnt;
        return true;
    }
    if (ft == FRAME_PING) {
        w.putU8(FRAME_PING);
        return !w.err;
    }
    if (ft == FRAME_ACK || ft == FRAME_ACK_ECN) {
        w.putU8(ft);
        w.putVarint(f.largestAcked);
        w.putVarint(f.ackDelay);
        w.putVarint(cast(ulong)f.extraRangeCount);
        w.putVarint(f.firstAckRange);
        for (uint i = 0; i < f.extraRangeCount; i++) {
            w.putVarint(f.extraRanges[i].gap);
            w.putVarint(f.extraRanges[i].ackRangeLen);
        }
        if (ft == FRAME_ACK_ECN) {
            w.putVarint(f.ect0);
            w.putVarint(f.ect1);
            w.putVarint(f.ecnCe);
        }
        return !w.err;
    }
    if (ft == FRAME_RESET_STREAM) {
        w.putU8(ft);
        w.putVarint(f.streamId);
        w.putVarint(f.errorCode);
        w.putVarint(f.maxVal); // final_size
        return !w.err;
    }
    if (ft == FRAME_STOP_SENDING) {
        w.putU8(ft);
        w.putVarint(f.streamId);
        w.putVarint(f.errorCode);
        return !w.err;
    }
    if (ft == FRAME_CRYPTO) {
        w.putU8(ft);
        w.putVarint(f.offset);
        w.putVarint(cast(ulong)f.dataLen);
        w.putBytes(f.data, f.dataLen);
        return !w.err;
    }
    if (ft >= FRAME_STREAM_BASE && ft <= 0x0F) {
        ubyte flags = FRAME_STREAM_BASE;
        if (f.fin) flags |= 0x01;
        if (f.hasLen) flags |= 0x02;
        if (f.hasOff || f.offset > 0) flags |= 0x04;
        w.putU8(flags);
        w.putVarint(f.streamId);
        if ((flags & 0x04) != 0) w.putVarint(f.offset);
        if ((flags & 0x02) != 0) w.putVarint(cast(ulong)f.dataLen);
        w.putBytes(f.data, f.dataLen);
        return !w.err;
    }
    if (ft == FRAME_MAX_DATA || ft == FRAME_MAX_STREAMS_BIDI || ft == FRAME_MAX_STREAMS_UNI ||
        ft == FRAME_DATA_BLOCKED || ft == FRAME_RETIRE_CID) {
        w.putU8(ft);
        w.putVarint(f.maxVal);
        return !w.err;
    }
    if (ft == FRAME_MAX_STREAM_DATA || ft == FRAME_STREAM_BLOCKED) {
        w.putU8(ft);
        w.putVarint(f.streamId);
        w.putVarint(f.maxVal);
        return !w.err;
    }
    if (ft == FRAME_NEW_CID) {
        w.putU8(ft);
        w.putVarint(f.cidSeq);
        w.putVarint(f.retirePriorTo);
        w.putU8(f.cidLen);
        w.putBytes(f.cid.ptr, f.cidLen);
        w.putBytes(f.resetToken.ptr, 16);
        return !w.err;
    }
    if (ft == FRAME_PATH_CHALLENGE || ft == FRAME_PATH_RESPONSE) {
        w.putU8(ft);
        w.putBytes(f.pathData.ptr, 8);
        return !w.err;
    }
    if (ft == FRAME_CONN_CLOSE_T || ft == FRAME_CONN_CLOSE_A) {
        w.putU8(ft);
        w.putVarint(f.errorCode);
        if (ft == FRAME_CONN_CLOSE_T) w.putVarint(f.triggerFrameType);
        w.putVarint(cast(ulong)f.dataLen);
        w.putBytes(f.data, f.dataLen);
        return !w.err;
    }
    w.err = true;
    return false;
}

int decodeQuicFrame(const(ubyte)* src, size_t len, QuicFrame* outF) {
    if (len == 0) return -1;
    memset(outF, 0, QuicFrame.sizeof);

    ulong ft64 = 0;
    int tlen = decodeQuicVarint(src, len, &ft64);
    if (tlen <= 0 || ft64 > 0x1D) return -1;
    ubyte ft = cast(ubyte)ft64;
    outF.frameType = ft;
    size_t pos = cast(size_t)tlen;

    if (ft == FRAME_PADDING) {
        uint cnt = 1;
        while (pos < len && src[pos] == 0) {
            pos++;
            cnt++;
        }
        outF.paddingCount = cnt;
        return cast(int)pos;
    }
    if (ft == FRAME_PING) {
        return cast(int)pos;
    }
    if (ft == FRAME_ACK || ft == FRAME_ACK_ECN) {
        ulong rc = 0;
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.largestAcked); if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.ackDelay);     if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &rc);                if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.firstAckRange);if (n <= 0) return -1; pos += n;
        if (rc > MAX_ACK_RANGES) return -1;
        outF.extraRangeCount = cast(uint)rc;
        for (uint i = 0; i < outF.extraRangeCount; i++) {
            n = decodeQuicVarint(src + pos, len - pos, &outF.extraRanges[i].gap);         if (n <= 0) return -1; pos += n;
            n = decodeQuicVarint(src + pos, len - pos, &outF.extraRanges[i].ackRangeLen); if (n <= 0) return -1; pos += n;
        }
        if (ft == FRAME_ACK_ECN) {
            n = decodeQuicVarint(src + pos, len - pos, &outF.ect0);  if (n <= 0) return -1; pos += n;
            n = decodeQuicVarint(src + pos, len - pos, &outF.ect1);  if (n <= 0) return -1; pos += n;
            n = decodeQuicVarint(src + pos, len - pos, &outF.ecnCe); if (n <= 0) return -1; pos += n;
        }
        return cast(int)pos;
    }
    if (ft == FRAME_RESET_STREAM) {
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.streamId);  if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.errorCode); if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.maxVal);    if (n <= 0) return -1; pos += n;
        return cast(int)pos;
    }
    if (ft == FRAME_STOP_SENDING) {
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.streamId);  if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.errorCode); if (n <= 0) return -1; pos += n;
        return cast(int)pos;
    }
    if (ft == FRAME_CRYPTO) {
        ulong dlen = 0;
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.offset); if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &dlen);        if (n <= 0) return -1; pos += n;
        if (dlen > len - pos) return -1;
        outF.data = src + pos;
        outF.dataLen = cast(size_t)dlen;
        pos += cast(size_t)dlen;
        return cast(int)pos;
    }
    if (ft >= FRAME_STREAM_BASE && ft <= 0x0F) {
        outF.fin = (ft & 0x01) != 0;
        outF.hasLen = (ft & 0x02) != 0;
        outF.hasOff = (ft & 0x04) != 0;
        int n = decodeQuicVarint(src + pos, len - pos, &outF.streamId);
        if (n <= 0) return -1;
        pos += n;
        if (outF.hasOff) {
            n = decodeQuicVarint(src + pos, len - pos, &outF.offset);
            if (n <= 0) return -1;
            pos += n;
        }
        size_t dlen = len - pos;
        if (outF.hasLen) {
            ulong dl64 = 0;
            n = decodeQuicVarint(src + pos, len - pos, &dl64);
            if (n <= 0 || dl64 > len - (pos + n)) return -1;
            pos += n;
            dlen = cast(size_t)dl64;
        }
        outF.data = src + pos;
        outF.dataLen = dlen;
        pos += dlen;
        return cast(int)pos;
    }
    if (ft == FRAME_MAX_DATA || ft == FRAME_MAX_STREAMS_BIDI || ft == FRAME_MAX_STREAMS_UNI ||
        ft == FRAME_DATA_BLOCKED || ft == FRAME_RETIRE_CID) {
        int n = decodeQuicVarint(src + pos, len - pos, &outF.maxVal);
        if (n <= 0) return -1;
        pos += n;
        return cast(int)pos;
    }
    if (ft == FRAME_MAX_STREAM_DATA || ft == FRAME_STREAM_BLOCKED) {
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.streamId); if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.maxVal);   if (n <= 0) return -1; pos += n;
        return cast(int)pos;
    }
    if (ft == FRAME_NEW_CID) {
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.cidSeq);        if (n <= 0) return -1; pos += n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.retirePriorTo); if (n <= 0) return -1; pos += n;
        if (pos >= len) return -1;
        ubyte clen = src[pos++];
        if (clen < 1 || clen > 20 || pos + clen + 16 > len) return -1;
        outF.cidLen = clen;
        memcpy(outF.cid.ptr, src + pos, clen);
        pos += clen;
        memcpy(outF.resetToken.ptr, src + pos, 16);
        pos += 16;
        return cast(int)pos;
    }
    if (ft == FRAME_PATH_CHALLENGE || ft == FRAME_PATH_RESPONSE) {
        if (pos + 8 > len) return -1;
        memcpy(outF.pathData.ptr, src + pos, 8);
        pos += 8;
        return cast(int)pos;
    }
    if (ft == FRAME_CONN_CLOSE_T || ft == FRAME_CONN_CLOSE_A) {
        int n;
        n = decodeQuicVarint(src + pos, len - pos, &outF.errorCode); if (n <= 0) return -1; pos += n;
        if (ft == FRAME_CONN_CLOSE_T) {
            n = decodeQuicVarint(src + pos, len - pos, &outF.triggerFrameType);
            if (n <= 0) return -1;
            pos += n;
        }
        ulong rlen = 0;
        n = decodeQuicVarint(src + pos, len - pos, &rlen);
        if (n <= 0 || rlen > len - (pos + n)) return -1;
        pos += n;
        outF.data = src + pos;
        outF.dataLen = cast(size_t)rlen;
        pos += cast(size_t)rlen;
        return cast(int)pos;
    }
    return -1;
}
