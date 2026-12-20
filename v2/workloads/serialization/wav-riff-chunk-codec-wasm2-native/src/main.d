module main;

import riff;
import wav;

@nogc nothrow:

extern(C) void* memset(void* dst, int val, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte c = cast(ubyte)val;
    for (size_t i = 0; i < n; i++) d[i] = c;
    return dst;
}

extern(C) void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

private RiffWriter gWriter;
private RiffReader gReader;

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong hashBytes(ulong h, const(ubyte)* p, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= cast(ulong)p[i];
        h *= 1099511628211UL;
    }
    return h;
}

private int synthWave16(int idx, int ch, int seed) {
    int phase = ((idx * (17 + ch * 11) + seed * 31) & 1023) - 512;
    int tri = phase < 0 ? -phase : phase;
    return (tri - 256) * 110;
}

private float synthWaveF32(int idx, int ch, int seed) {
    int v = synthWave16(idx, ch, seed);
    return cast(float)v / 32768.0f;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    for (int round = 0; round < 12; round++) {
        // Case 1: Classic Stereo 16-bit PCM with odd-length LIST/INFO strings and JUNK padding
        {
            gWriter.reset();
            gWriter.beginContainer(FCC_RIFF, FCC_WAVE);

            WavFormat fmt;
            fmt.formatTag = WAVE_FORMAT_PCM;
            fmt.channels = 2;
            fmt.sampleRate = 48000;
            fmt.bitsPerSample = 16;
            fmt.blockAlign = 4;
            fmt.byteRate = 48000 * 4;
            fmt.isExtensible = false;
            writeFmtChunk(&gWriter, &fmt);

            gWriter.beginContainer(FCC_LIST, FCC_INFO);
            gWriter.writeZStringChunk(FCC_INAM, "Glorp Test Tone"); // 16 bytes even
            gWriter.writeZStringChunk(FCC_IART, "DSP Lab");         // 8 bytes even
            gWriter.writeZStringChunk(FCC_ISFT, "glorp-wav");       // 10 bytes even
            gWriter.writeZStringChunk(FCC_ICMT, "odd-len!");        // 9 bytes -> tests odd padding!
            gWriter.endChunk();

            gWriter.beginChunk(FCC_JUNK);
            gWriter.putU8(0xAA);
            gWriter.putU8(0xBB);
            gWriter.putU8(0xCC); // 3 bytes -> tests odd padding!
            gWriter.endChunk();

            enum FRAMES = 256;
            gWriter.beginChunk(FCC_DATA);
            for (int i = 0; i < FRAMES; i++) {
                gWriter.putI16(cast(short)synthWave16(i, 0, round));
                gWriter.putI16(cast(short)synthWave16(i, 1, round));
            }
            gWriter.endChunk();
            gWriter.endChunk(); // RIFF

            if (gWriter.err) return 0xDEAD0001UL;
            gReader.init(&gWriter.buf[0], gWriter.pos);
            WavParsedInfo info;
            if (!parseWavContainer(&gReader, info)) return 0xDEAD0002UL;
            if (info.fmt.channels != 2 || info.paddingBytesSeen < 2) return 0xDEAD0003UL;

            // Verify PCM sample round-trip
            for (int i = 0; i < FRAMES; i++) {
                short s0 = gReader.getI16(info.dataOffset + cast(uint)(i * 4));
                short s1 = gReader.getI16(info.dataOffset + cast(uint)(i * 4 + 2));
                if (s0 != cast(short)synthWave16(i, 0, round) ||
                    s1 != cast(short)synthWave16(i, 1, round)) {
                    return 0xDEAD0004UL;
                }
            }
            h = hashBytes(h, &gWriter.buf[0], gWriter.pos);
            h = mix64(h, info.infoBytes);
        }

        // Case 2: 5.1 Surround 24-bit WAVE_FORMAT_EXTENSIBLE with fact + cue chunks
        {
            gWriter.reset();
            gWriter.beginContainer(FCC_RIFF, FCC_WAVE);

            WavFormat fmt;
            fmt.formatTag = WAVE_FORMAT_EXTENSIBLE;
            fmt.channels = 6;
            fmt.sampleRate = 96000;
            fmt.bitsPerSample = 24;
            fmt.blockAlign = 18;
            fmt.byteRate = 96000 * 18;
            fmt.isExtensible = true;
            fmt.validBitsPerSample = 24;
            fmt.channelMask = 0x0000003Fu; // FL|FR|FC|LFE|BL|BR
            for (int i = 0; i < 16; i++) fmt.subFormat[i] = GUID_SUBTYPE_PCM[i];
            writeFmtChunk(&gWriter, &fmt);

            enum FRAMES_51 = 128;
            writeFactChunk(&gWriter, FRAMES_51);

            WavCuePoint[2] cues;
            cues[0].id = 1; cues[0].position = 0;  cues[0].fccChunk = FCC_DATA; cues[0].chunkStart = 0; cues[0].blockStart = 0; cues[0].sampleOffset = 0;
            cues[1].id = 2; cues[1].position = 64; cues[1].fccChunk = FCC_DATA; cues[1].chunkStart = 0; cues[1].blockStart = 0; cues[1].sampleOffset = 64;
            writeCueChunk(&gWriter, &cues[0], 2);

            gWriter.beginChunk(FCC_DATA);
            for (int i = 0; i < FRAMES_51; i++) {
                for (int ch = 0; ch < 6; ch++) {
                    int s24 = synthWave16(i, ch, round) * 256;
                    gWriter.putU8(cast(ubyte)(s24 & 0xff));
                    gWriter.putU8(cast(ubyte)((s24 >> 8) & 0xff));
                    gWriter.putU8(cast(ubyte)((s24 >> 16) & 0xff));
                }
            }
            gWriter.endChunk();
            gWriter.endChunk(); // RIFF

            if (gWriter.err) return 0xDEAD0005UL;
            gReader.init(&gWriter.buf[0], gWriter.pos);
            WavParsedInfo info;
            if (!parseWavContainer(&gReader, info)) return 0xDEAD0006UL;
            if (!info.fmt.isExtensible || info.fmt.channelMask != 0x3Fu ||
                !guidEquals(&info.fmt.subFormat[0], &GUID_SUBTYPE_PCM[0]) ||
                !info.hasFact || info.factSamples != FRAMES_51 || info.cueCount != 2) {
                return 0xDEAD0007UL;
            }
            h = hashBytes(h, &gWriter.buf[0], gWriter.pos);
            h = mix64(h, info.cueDigest);
        }

        // Case 3: Quad 32-bit IEEE Float WAVE_FORMAT_EXTENSIBLE with GUID_SUBTYPE_IEEE_FLOAT
        {
            gWriter.reset();
            gWriter.beginContainer(FCC_RIFF, FCC_WAVE);

            WavFormat fmt;
            fmt.formatTag = WAVE_FORMAT_EXTENSIBLE;
            fmt.channels = 4;
            fmt.sampleRate = 44100;
            fmt.bitsPerSample = 32;
            fmt.blockAlign = 16;
            fmt.byteRate = 44100 * 16;
            fmt.isExtensible = true;
            fmt.validBitsPerSample = 32;
            fmt.channelMask = 0x00000033u; // FL|FR|BL|BR
            for (int i = 0; i < 16; i++) fmt.subFormat[i] = GUID_SUBTYPE_IEEE_FLOAT[i];
            writeFmtChunk(&gWriter, &fmt);

            enum FRAMES_F32 = 160;
            writeFactChunk(&gWriter, FRAMES_F32);

            gWriter.beginChunk(FCC_DATA);
            for (int i = 0; i < FRAMES_F32; i++) {
                for (int ch = 0; ch < 4; ch++) {
                    gWriter.putF32(synthWaveF32(i, ch, round));
                }
            }
            gWriter.endChunk();
            gWriter.endChunk(); // RIFF

            if (gWriter.err) return 0xDEAD0008UL;
            gReader.init(&gWriter.buf[0], gWriter.pos);
            WavParsedInfo info;
            if (!parseWavContainer(&gReader, info)) return 0xDEAD0009UL;
            if (!guidEquals(&info.fmt.subFormat[0], &GUID_SUBTYPE_IEEE_FLOAT[0])) {
                return 0xDEAD000AUL;
            }
            for (int i = 0; i < FRAMES_F32; i++) {
                for (int ch = 0; ch < 4; ch++) {
                    float got = gReader.getF32(info.dataOffset + cast(uint)((i * 4 + ch) * 4));
                    float exp = synthWaveF32(i, ch, round);
                    if (*cast(uint*)&got != *cast(uint*)&exp) return 0xDEAD000BUL;
                }
            }
            h = hashBytes(h, &gWriter.buf[0], gWriter.pos);
            h = mix64(h, info.totalChunks);
        }
    }

    return h;
}
