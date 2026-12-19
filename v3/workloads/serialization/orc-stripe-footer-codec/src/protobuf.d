module protobuf;

import orc_types;

enum WireType : ubyte {
    VARINT = 0,
    FIXED64 = 1,
    LEN_DELIM = 2,
    FIXED32 = 5,
}

@nogc nothrow {
    ulong zigzagEncode(long v) {
        return (cast(ulong) v << 1) ^ cast(ulong)(v >> 63);
    }

    long zigzagDecode(ulong u) {
        return cast(long)((u >> 1) ^ -(cast(long)(u & 1)));
    }

    void pbWriteVarint(ref ByteBuf b, ulong v) {
        while (v >= 0x80) {
            b.putByte(cast(ubyte)((v & 0x7F) | 0x80));
            v >>= 7;
        }
        b.putByte(cast(ubyte) v);
    }

    void pbWriteTag(ref ByteBuf b, uint fieldNum, WireType wt) {
        pbWriteVarint(b, (cast(ulong) fieldNum << 3) | cast(ulong) wt);
    }

    void pbWriteUint64(ref ByteBuf b, uint fieldNum, ulong v) {
        pbWriteTag(b, fieldNum, WireType.VARINT);
        pbWriteVarint(b, v);
    }

    void pbWriteSint64(ref ByteBuf b, uint fieldNum, long v) {
        pbWriteTag(b, fieldNum, WireType.VARINT);
        pbWriteVarint(b, zigzagEncode(v));
    }

    void pbWriteBool(ref ByteBuf b, uint fieldNum, bool v) {
        pbWriteTag(b, fieldNum, WireType.VARINT);
        b.putByte(v ? 1 : 0);
    }

    void pbWriteDouble(ref ByteBuf b, uint fieldNum, double v) {
        pbWriteTag(b, fieldNum, WireType.FIXED64);
        b.putDoubleLE(v);
    }

    void pbWriteBytes(ref ByteBuf b, uint fieldNum, const(ubyte)* data, size_t n) {
        pbWriteTag(b, fieldNum, WireType.LEN_DELIM);
        pbWriteVarint(b, n);
        b.putBytes(data, n);
    }

    void pbWritePackedU64(ref ByteBuf b, uint fieldNum, const(ulong)* vals, size_t n) {
        if (n == 0) return;
        ByteBuf sub;
        sub.initCap(n * 8);
        for (size_t i = 0; i < n; i++) {
            pbWriteVarint(sub, vals[i]);
        }
        pbWriteBytes(b, fieldNum, sub.ptr, sub.len);
        glorp_free(sub.ptr);
    }

    void pbWritePackedFixed64(ref ByteBuf b, uint fieldNum, const(ulong)* vals, size_t n) {
        if (n == 0) return;
        pbWriteTag(b, fieldNum, WireType.LEN_DELIM);
        pbWriteVarint(b, n * 8);
        for (size_t i = 0; i < n; i++) {
            b.putU64LE(vals[i]);
        }
    }

    /// Serialize ORC ColumnStatistics protobuf message
    void pbEncodeColumnStats(ref ByteBuf outBuf, ref const ColumnStats st) {
        pbWriteUint64(outBuf, 1, st.numberOfValues);
        if (st.hasInt) {
            ByteBuf sub;
            sub.initCap(32);
            pbWriteSint64(sub, 1, st.intMin);
            pbWriteSint64(sub, 2, st.intMax);
            pbWriteSint64(sub, 3, st.intSum);
            pbWriteBytes(outBuf, 2, sub.ptr, sub.len);
            glorp_free(sub.ptr);
        }
        if (st.hasDouble) {
            ByteBuf sub;
            sub.initCap(32);
            pbWriteDouble(sub, 1, st.dblMin);
            pbWriteDouble(sub, 2, st.dblMax);
            pbWriteDouble(sub, 3, st.dblSum);
            pbWriteBytes(outBuf, 3, sub.ptr, sub.len);
            glorp_free(sub.ptr);
        }
        if (st.hasString) {
            ByteBuf sub;
            sub.initCap(48);
            pbWriteBytes(sub, 1, st.strMin.ptr, st.strMinLen);
            pbWriteBytes(sub, 2, st.strMax.ptr, st.strMaxLen);
            pbWriteSint64(sub, 3, cast(long) st.strTotalLen);
            pbWriteBytes(outBuf, 4, sub.ptr, sub.len);
            glorp_free(sub.ptr);
        }
        if (st.hasBucket) {
            ByteBuf sub;
            sub.initCap(16);
            pbWriteUint64(sub, 1, st.trueCount);
            pbWriteBytes(outBuf, 5, sub.ptr, sub.len);
            glorp_free(sub.ptr);
        }
        pbWriteBool(outBuf, 10, st.hasNull);
    }
}

struct PbReader {
    const(ubyte)* data;
    size_t len;
    size_t pos;

@nogc nothrow:
    void init(const(ubyte)* p, size_t n) {
        data = p;
        len = n;
        pos = 0;
    }

    bool eof() const {
        return pos >= len;
    }

    bool readVarint(out ulong v) {
        v = 0;
        uint shift = 0;
        while (pos < len && shift < 64) {
            ubyte b = data[pos++];
            v |= (cast(ulong)(b & 0x7F)) << shift;
            if ((b & 0x80) == 0) return true;
            shift += 7;
        }
        return false;
    }

    bool readTag(out uint fieldNum, out WireType wt) {
        ulong raw;
        if (!readVarint(raw)) return false;
        wt = cast(WireType)(raw & 7);
        fieldNum = cast(uint)(raw >> 3);
        return fieldNum != 0;
    }

    bool readFixed64(out ulong v) {
        if (pos + 8 > len) return false;
        v = cast(ulong) data[pos + 0]
            | (cast(ulong) data[pos + 1] << 8)
            | (cast(ulong) data[pos + 2] << 16)
            | (cast(ulong) data[pos + 3] << 24)
            | (cast(ulong) data[pos + 4] << 32)
            | (cast(ulong) data[pos + 5] << 40)
            | (cast(ulong) data[pos + 6] << 48)
            | (cast(ulong) data[pos + 7] << 56);
        pos += 8;
        return true;
    }

    bool readDouble(out double d) {
        ulong bits;
        if (!readFixed64(bits)) return false;
        d = *cast(double*)&bits;
        return true;
    }

    bool readBytes(out const(ubyte)* slice, out size_t n) {
        ulong slen;
        if (!readVarint(slen)) return false;
        if (pos + slen > len) return false;
        slice = data + pos;
        n = cast(size_t) slen;
        pos += n;
        return true;
    }

    bool skipField(WireType wt) {
        ulong dummy;
        const(ubyte)* sp;
        size_t sn;
        final switch (wt) {
            case WireType.VARINT: return readVarint(dummy);
            case WireType.FIXED64: return readFixed64(dummy);
            case WireType.LEN_DELIM: return readBytes(sp, sn);
            case WireType.FIXED32:
                if (pos + 4 > len) return false;
                pos += 4;
                return true;
        }
    }
}

@nogc nothrow bool pbDecodeColumnStats(const(ubyte)* data, size_t len, ref ColumnStats st) {
    st.clear();
    PbReader r;
    r.init(data, len);
    while (!r.eof()) {
        uint f;
        WireType wt;
        if (!r.readTag(f, wt)) return false;
        if (f == 1 && wt == WireType.VARINT) {
            if (!r.readVarint(st.numberOfValues)) return false;
        } else if (f == 2 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!r.readBytes(sp, sn)) return false;
            st.hasInt = true;
            PbReader sr;
            sr.init(sp, sn);
            while (!sr.eof()) {
                uint sf;
                WireType swt;
                if (!sr.readTag(sf, swt)) return false;
                ulong uv;
                if (!sr.readVarint(uv)) return false;
                if (sf == 1) st.intMin = zigzagDecode(uv);
                else if (sf == 2) st.intMax = zigzagDecode(uv);
                else if (sf == 3) st.intSum = zigzagDecode(uv);
            }
        } else if (f == 3 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!r.readBytes(sp, sn)) return false;
            st.hasDouble = true;
            PbReader sr;
            sr.init(sp, sn);
            while (!sr.eof()) {
                uint sf;
                WireType swt;
                if (!sr.readTag(sf, swt)) return false;
                double dv;
                if (!sr.readDouble(dv)) return false;
                if (sf == 1) st.dblMin = dv;
                else if (sf == 2) st.dblMax = dv;
                else if (sf == 3) st.dblSum = dv;
            }
        } else if (f == 4 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!r.readBytes(sp, sn)) return false;
            st.hasString = true;
            PbReader sr;
            sr.init(sp, sn);
            while (!sr.eof()) {
                uint sf;
                WireType swt;
                if (!sr.readTag(sf, swt)) return false;
                if (sf == 1 || sf == 2) {
                    const(ubyte)* bs;
                    size_t bn;
                    if (!sr.readBytes(bs, bn)) return false;
                    size_t c = bn > 16 ? 16 : bn;
                    if (sf == 1) {
                        memcpy(st.strMin.ptr, bs, c);
                        st.strMinLen = cast(ubyte) c;
                    } else {
                        memcpy(st.strMax.ptr, bs, c);
                        st.strMaxLen = cast(ubyte) c;
                    }
                } else if (sf == 3) {
                    ulong uv;
                    if (!sr.readVarint(uv)) return false;
                    st.strTotalLen = cast(ulong) zigzagDecode(uv);
                } else {
                    if (!sr.skipField(swt)) return false;
                }
            }
        } else if (f == 5 && wt == WireType.LEN_DELIM) {
            const(ubyte)* sp;
            size_t sn;
            if (!r.readBytes(sp, sn)) return false;
            st.hasBucket = true;
            PbReader sr;
            sr.init(sp, sn);
            while (!sr.eof()) {
                uint sf;
                WireType swt;
                if (!sr.readTag(sf, swt)) return false;
                if (sf == 1) {
                    if (!sr.readVarint(st.trueCount)) return false;
                } else {
                    if (!sr.skipField(swt)) return false;
                }
            }
        } else if (f == 10 && wt == WireType.VARINT) {
            ulong bv;
            if (!r.readVarint(bv)) return false;
            st.hasNull = bv != 0;
        } else {
            if (!r.skipField(wt)) return false;
        }
    }
    return true;
}
