module wav;

import riff;

@nogc nothrow:

enum ushort WAVE_FORMAT_PCM        = 0x0001;
enum ushort WAVE_FORMAT_IEEE_FLOAT = 0x0003;
enum ushort WAVE_FORMAT_EXTENSIBLE = 0xFFFE;

// KSDATAFORMAT_SUBTYPE_PCM: {00000001-0000-0010-8000-00aa00389b71}
immutable ubyte[16] GUID_SUBTYPE_PCM = [
    0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71
];

// KSDATAFORMAT_SUBTYPE_IEEE_FLOAT: {00000003-0000-0010-8000-00aa00389b71}
immutable ubyte[16] GUID_SUBTYPE_IEEE_FLOAT = [
    0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00,
    0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71
];

struct WavFormat {
    ushort formatTag;
    ushort channels;
    uint sampleRate;
    uint byteRate;
    ushort blockAlign;
    ushort bitsPerSample;
    ushort cbSize;
    ushort validBitsPerSample;
    uint channelMask;
    ubyte[16] subFormat;
    bool isExtensible;
}

struct WavCuePoint {
    uint id;
    uint position;
    uint fccChunk;
    uint chunkStart;
    uint blockStart;
    uint sampleOffset;
}

struct WavParsedInfo {
    WavFormat fmt;
    bool hasFmt;
    bool hasFact;
    uint factSamples;
    uint dataOffset;
    uint dataBytes;
    uint infoSubchunks;
    uint infoBytes;
    uint cueCount;
    ulong cueDigest;
    uint paddingBytesSeen;
    uint totalChunks;
}

void writeFmtChunk(RiffWriter* w, const(WavFormat)* fmt) {
    w.beginChunk(FCC_FMT);
    w.putU16(fmt.formatTag);
    w.putU16(fmt.channels);
    w.putU32(fmt.sampleRate);
    w.putU32(fmt.byteRate);
    w.putU16(fmt.blockAlign);
    w.putU16(fmt.bitsPerSample);
    if (fmt.isExtensible) {
        w.putU16(22); // cbSize
        w.putU16(fmt.validBitsPerSample);
        w.putU32(fmt.channelMask);
        w.putBytes(&fmt.subFormat[0], 16);
    } else if (fmt.formatTag == WAVE_FORMAT_IEEE_FLOAT) {
        w.putU16(0); // cbSize=0 allowed for non-PCM
    }
    w.endChunk();
}

void writeFactChunk(RiffWriter* w, uint sampleLength) {
    w.beginChunk(FCC_FACT);
    w.putU32(sampleLength);
    w.endChunk();
}

void writeCueChunk(RiffWriter* w, const(WavCuePoint)* cues, uint count) {
    w.beginChunk(FCC_CUE);
    w.putU32(count);
    for (uint i = 0; i < count; i++) {
        w.putU32(cues[i].id);
        w.putU32(cues[i].position);
        w.putU32(cues[i].fccChunk);
        w.putU32(cues[i].chunkStart);
        w.putU32(cues[i].blockStart);
        w.putU32(cues[i].sampleOffset);
    }
    w.endChunk();
}

bool guidEquals(const(ubyte)* a, const(ubyte)* b) {
    for (int i = 0; i < 16; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

bool parseWavContainer(const(RiffReader)* r, out WavParsedInfo info) {
    info.hasFmt = false;
    info.hasFact = false;
    info.factSamples = 0;
    info.dataOffset = 0;
    info.dataBytes = 0;
    info.infoSubchunks = 0;
    info.infoBytes = 0;
    info.cueCount = 0;
    info.cueDigest = 14695981039346656037UL;
    info.paddingBytesSeen = 0;
    info.totalChunks = 0;

    RiffChunkView root;
    uint rootNext = 0;
    if (!r.readChunkHeader(0, root, rootNext)) return false;
    if (root.fourcc != FCC_RIFF || root.size < 4) return false;
    if (r.getU32(root.offset) != FCC_WAVE) return false;

    uint cursor = root.offset + 4;
    uint end = root.offset + root.size;
    while (cursor < end) {
        RiffChunkView c;
        uint nextC = 0;
        if (!r.readChunkHeader(cursor, c, nextC)) return false;
        info.totalChunks++;
        if ((c.size & 1u) != 0) info.paddingBytesSeen++;

        if (c.fourcc == FCC_FMT) {
            if (c.size < 16) return false;
            info.fmt.formatTag = r.getU16(c.offset);
            info.fmt.channels = r.getU16(c.offset + 2);
            info.fmt.sampleRate = r.getU32(c.offset + 4);
            info.fmt.byteRate = r.getU32(c.offset + 8);
            info.fmt.blockAlign = r.getU16(c.offset + 12);
            info.fmt.bitsPerSample = r.getU16(c.offset + 14);
            info.fmt.isExtensible = false;
            info.fmt.cbSize = 0;
            if (c.size >= 18) {
                info.fmt.cbSize = r.getU16(c.offset + 16);
            }
            if (info.fmt.formatTag == WAVE_FORMAT_EXTENSIBLE) {
                if (c.size < 40 || info.fmt.cbSize < 22) return false;
                info.fmt.isExtensible = true;
                info.fmt.validBitsPerSample = r.getU16(c.offset + 18);
                info.fmt.channelMask = r.getU32(c.offset + 20);
                for (int i = 0; i < 16; i++) {
                    info.fmt.subFormat[i] = r.data[c.offset + 24 + i];
                }
            }
            info.hasFmt = true;
        } else if (c.fourcc == FCC_FACT) {
            if (c.size < 4) return false;
            info.hasFact = true;
            info.factSamples = r.getU32(c.offset);
        } else if (c.fourcc == FCC_DATA) {
            info.dataOffset = c.offset;
            info.dataBytes = c.size;
        } else if (c.fourcc == FCC_LIST) {
            if (c.size < 4) return false;
            uint listType = r.getU32(c.offset);
            if (listType == FCC_INFO) {
                uint subCur = c.offset + 4;
                uint subEnd = c.offset + c.size;
                while (subCur < subEnd) {
                    RiffChunkView sub;
                    uint subNext = 0;
                    if (!r.readChunkHeader(subCur, sub, subNext)) return false;
                    info.infoSubchunks++;
                    info.infoBytes += sub.size;
                    if ((sub.size & 1u) != 0) info.paddingBytesSeen++;
                    subCur = subNext;
                }
            }
        } else if (c.fourcc == FCC_CUE) {
            if (c.size < 4) return false;
            uint cnt = r.getU32(c.offset);
            if (c.size < 4 + cnt * 24) return false;
            info.cueCount = cnt;
            for (uint i = 0; i < cnt; i++) {
                uint base = c.offset + 4 + i * 24;
                uint cid = r.getU32(base);
                uint pos = r.getU32(base + 4);
                uint off = r.getU32(base + 20);
                info.cueDigest = (info.cueDigest ^ (cast(ulong)cid | (cast(ulong)pos << 16) | (cast(ulong)off << 32))) * 1099511628211UL;
            }
        }
        cursor = nextC;
    }
    return info.hasFmt && info.dataBytes > 0;
}
