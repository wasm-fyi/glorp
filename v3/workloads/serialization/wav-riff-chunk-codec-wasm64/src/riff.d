module riff;

@nogc nothrow:

enum MAX_RIFF_BYTES = 65536;
enum MAX_CHUNK_STACK = 8;

uint makeFourCC(char a, char b, char c, char d) {
    return (cast(uint)cast(ubyte)a)
         | ((cast(uint)cast(ubyte)b) << 8)
         | ((cast(uint)cast(ubyte)c) << 16)
         | ((cast(uint)cast(ubyte)d) << 24);
}

enum uint FCC_RIFF = makeFourCC('R', 'I', 'F', 'F');
enum uint FCC_WAVE = makeFourCC('W', 'A', 'V', 'E');
enum uint FCC_LIST = makeFourCC('L', 'I', 'S', 'T');
enum uint FCC_INFO = makeFourCC('I', 'N', 'F', 'O');
enum uint FCC_FMT  = makeFourCC('f', 'm', 't', ' ');
enum uint FCC_FACT = makeFourCC('f', 'a', 'c', 't');
enum uint FCC_DATA = makeFourCC('d', 'a', 't', 'a');
enum uint FCC_CUE  = makeFourCC('c', 'u', 'e', ' ');
enum uint FCC_JUNK = makeFourCC('J', 'U', 'N', 'K');
enum uint FCC_INAM = makeFourCC('I', 'N', 'A', 'M');
enum uint FCC_IART = makeFourCC('I', 'A', 'R', 'T');
enum uint FCC_ICMT = makeFourCC('I', 'C', 'M', 'T');
enum uint FCC_ISFT = makeFourCC('I', 'S', 'F', 'T');

struct ChunkFrame {
    uint headerOff;
    uint payloadStart;
}

struct RiffWriter {
    @nogc nothrow:
    ubyte[MAX_RIFF_BYTES] buf = 0;
    uint pos;
    ChunkFrame[MAX_CHUNK_STACK] stack;
    int depth;
    bool err;

    void reset() {
        pos = 0;
        depth = 0;
        err = false;
    }

    void putU8(ubyte v) {
        if (pos < MAX_RIFF_BYTES) {
            buf[pos++] = v;
        } else {
            err = true;
        }
    }

    void putU16(ushort v) {
        putU8(cast(ubyte)(v & 0xff));
        putU8(cast(ubyte)((v >> 8) & 0xff));
    }

    void putI16(short v) {
        putU16(cast(ushort)v);
    }

    void putU32(uint v) {
        putU8(cast(ubyte)(v & 0xff));
        putU8(cast(ubyte)((v >> 8) & 0xff));
        putU8(cast(ubyte)((v >> 16) & 0xff));
        putU8(cast(ubyte)((v >> 24) & 0xff));
    }

    void putF32(float f) {
        uint bits = *cast(uint*)&f;
        putU32(bits);
    }

    void putBytes(const(ubyte)* data, uint len) {
        for (uint i = 0; i < len; i++) {
            putU8(data[i]);
        }
    }

    void patchU32(uint off, uint val) {
        if (off + 4 > MAX_RIFF_BYTES) {
            err = true;
            return;
        }
        buf[off + 0] = cast(ubyte)(val & 0xff);
        buf[off + 1] = cast(ubyte)((val >> 8) & 0xff);
        buf[off + 2] = cast(ubyte)((val >> 16) & 0xff);
        buf[off + 3] = cast(ubyte)((val >> 24) & 0xff);
    }

    void beginChunk(uint fourcc) {
        if (depth >= MAX_CHUNK_STACK) {
            err = true;
            return;
        }
        uint hdrOff = pos;
        putU32(fourcc);
        putU32(0); // size placeholder
        stack[depth].headerOff = hdrOff;
        stack[depth].payloadStart = pos;
        depth++;
    }

    void beginContainer(uint outerFourCC, uint formType) {
        beginChunk(outerFourCC);
        putU32(formType);
    }

    void endChunk() {
        if (depth <= 0) {
            err = true;
            return;
        }
        depth--;
        uint hdrOff = stack[depth].headerOff;
        uint start = stack[depth].payloadStart;
        uint size = pos - start;
        patchU32(hdrOff + 4, size);
        // RIFF requires even-byte alignment; pad byte is NOT included in chunk size
        if ((size & 1u) != 0) {
            putU8(0);
        }
    }

    void writeZStringChunk(uint fourcc, const(char)* s) {
        beginChunk(fourcc);
        int i = 0;
        while (s[i] != '\0') {
            putU8(cast(ubyte)s[i]);
            i++;
        }
        putU8(0); // NUL terminator inside INFO string
        endChunk();
    }
}

struct RiffChunkView {
    uint fourcc;
    uint offset; // payload offset
    uint size;
}

struct RiffReader {
    @nogc nothrow:
    const(ubyte)* data;
    uint len;

    void init(const(ubyte)* ptr, uint length) {
        data = ptr;
        len = length;
    }

    ushort getU16(uint off) const {
        if (off + 2 > len) return 0;
        return cast(ushort)data[off] | (cast(ushort)data[off + 1] << 8);
    }

    short getI16(uint off) const {
        return cast(short)getU16(off);
    }

    uint getU32(uint off) const {
        if (off + 4 > len) return 0;
        return cast(uint)data[off]
             | (cast(uint)data[off + 1] << 8)
             | (cast(uint)data[off + 2] << 16)
             | (cast(uint)data[off + 3] << 24);
    }

    float getF32(uint off) const {
        uint bits = getU32(off);
        return *cast(float*)&bits;
    }

    bool readChunkHeader(uint cursor, out RiffChunkView view, out uint nextCursor) const {
        if (cursor + 8 > len) return false;
        view.fourcc = getU32(cursor);
        view.size = getU32(cursor + 4);
        view.offset = cursor + 8;
        if (view.offset + view.size > len) return false;
        uint padded = view.size + (view.size & 1u);
        nextCursor = view.offset + padded;
        if (nextCursor > len) nextCursor = len;
        return true;
    }
}
