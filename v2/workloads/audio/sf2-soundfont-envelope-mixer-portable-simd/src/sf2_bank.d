module sf2_bank;

import sf2_types;

extern(C):

void* glorp_malloc(size_t size);
void* memcpy(void* dst, const(void)* src, size_t n);
void* memset(void* dst, int c, size_t n);
float sinf(float x);
float expf(float x);

private void writeU32LE(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xff);
    p[1] = cast(ubyte)((v >> 8) & 0xff);
    p[2] = cast(ubyte)((v >> 16) & 0xff);
    p[3] = cast(ubyte)((v >> 24) & 0xff);
}

private void writeU16LE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v & 0xff);
    p[1] = cast(ubyte)((v >> 8) & 0xff);
}

private uint readU32LE(const(ubyte)* p) {
    return cast(uint)p[0] | (cast(uint)p[1] << 8) | (cast(uint)p[2] << 16) | (cast(uint)p[3] << 24);
}

private ushort readU16LE(const(ubyte)* p) {
    return cast(ushort)(cast(uint)p[0] | (cast(uint)p[1] << 8));
}

private void writeTag(ubyte* p, const(char)* tag) {
    p[0] = cast(ubyte)tag[0];
    p[1] = cast(ubyte)tag[1];
    p[2] = cast(ubyte)tag[2];
    p[3] = cast(ubyte)tag[3];
}

private void writeName20(ubyte* dst, const(char)* name) {
    memset(dst, 0, 20);
    for (int i = 0; i < 19 && name[i] != 0; i++) {
        dst[i] = cast(ubyte)name[i];
    }
}

private void genSampleWave(short* dst, uint len, int kind) {
    const float twoPi = 6.28318530718f;
    // Period = 256 samples -> f0 = 44100 / 256 = 172.2656 Hz (MIDI note ~53, F3)
    const float baseFreq = 1.0f / 256.0f;
    for (uint n = 0; n < len; n++) {
        float ph = cast(float)n * baseFreq;
        float val = 0.0f;
        if (kind == 0) {
            // Concert Piano: bright attack harmonics decaying into warm loop tail
            float attDecay = expf(-cast(float)n / 1800.0f);
            val = 0.55f * sinf(twoPi * ph)
                + (0.30f * attDecay + 0.08f) * sinf(twoPi * 2.0f * ph)
                + (0.20f * attDecay + 0.03f) * sinf(twoPi * 3.0f * ph)
                + 0.12f * attDecay * sinf(twoPi * 5.0f * ph);
        } else if (kind == 1) {
            // Analog Brass: band-limited sawtooth-like rich harmonics
            for (int h = 1; h <= 7; h++) {
                float amp = (1.0f / cast(float)h) * (1.0f - 0.08f * cast(float)h);
                val += amp * sinf(twoPi * cast(float)h * ph);
            }
            val *= 0.48f;
        } else if (kind == 2) {
            // Orchestral Strings: detuned dual-oscillator chorus ensemble
            val = 0.42f * sinf(twoPi * ph)
                + 0.36f * sinf(twoPi * ph * 1.0035f + 0.5f)
                + 0.22f * sinf(twoPi * 2.0f * ph * 0.997f + 1.1f)
                + 0.10f * sinf(twoPi * 3.0f * ph);
        } else {
            // Slap Bass: punchy fundamental + 2nd/4th harmonic snap
            float snap = expf(-cast(float)n / 600.0f);
            val = 0.65f * sinf(twoPi * ph)
                + (0.25f + 0.25f * snap) * sinf(twoPi * 2.0f * ph)
                + 0.18f * snap * sinf(twoPi * 4.0f * ph);
        }
        int s = cast(int)(val * 28000.0f);
        if (s > 32767) s = 32767;
        if (s < -32768) s = -32768;
        dst[n] = cast(short)s;
    }
}

/// Constructs a complete SoundFont 2.04 RIFF `sfbk` binary image in memory64 and parses it.
bool buildAndParseSF2Bank(SF2ParsedBank* bank) {
    memset(bank, 0, SF2ParsedBank.sizeof);

    enum uint NUM_SAMPLES = 4;
    enum uint SAMPLE_LEN = 2048; // 8192 total PCM samples across 4 instruments + padding
    enum uint SMPL_TOTAL_SAMPLES = NUM_SAMPLES * (SAMPLE_LEN + 46);
    enum uint SMPL_BYTES = SMPL_TOTAL_SAMPLES * 2;

    ubyte* riff = cast(ubyte*)glorp_malloc(SMPL_BYTES + 8192);
    if (!riff) return false;

    uint pos = 12; // Leave space for RIFF header + 'sfbk'

    // 1. LIST 'INFO' chunk (ifil 2.04 + isng + INAM)
    uint infoStart = pos;
    writeTag(riff + pos, "LIST"); pos += 8;
    writeTag(riff + pos, "INFO"); pos += 4;
    // ifil subchunk
    writeTag(riff + pos, "ifil"); writeU32LE(riff + pos + 4, 4);
    writeU16LE(riff + pos + 8, 2); writeU16LE(riff + pos + 10, 4); pos += 12;
    // INAM subchunk
    writeTag(riff + pos, "INAM"); writeU32LE(riff + pos + 4, 16);
    memcpy(riff + pos + 8, "glorp-sf2-bank\0\0".ptr, 16); pos += 24;
    writeU32LE(riff + infoStart + 4, pos - infoStart - 8);

    // 2. LIST 'sdta' chunk with 'smpl' PCM data
    uint sdtaStart = pos;
    writeTag(riff + pos, "LIST"); pos += 8;
    writeTag(riff + pos, "sdta"); pos += 4;
    writeTag(riff + pos, "smpl"); writeU32LE(riff + pos + 4, SMPL_BYTES); pos += 8;
    short* smplPtr = cast(short*)(riff + pos);
    for (uint s = 0; s < NUM_SAMPLES; s++) {
        uint off = s * (SAMPLE_LEN + 46);
        genSampleWave(smplPtr + off, SAMPLE_LEN, cast(int)s);
        memset(smplPtr + off + SAMPLE_LEN, 0, 46 * 2);
    }
    pos += SMPL_BYTES;
    writeU32LE(riff + sdtaStart + 4, pos - sdtaStart - 8);

    // 3. LIST 'pdta' chunk (phdr, pbag, pmod, pgen, inst, ibag, imod, igen, shdr)
    uint pdtaStart = pos;
    writeTag(riff + pos, "LIST"); pos += 8;
    writeTag(riff + pos, "pdta"); pos += 4;

    // 3a. phdr (4 presets + EOP = 5 * 38 = 190 bytes)
    enum uint PHDR_REC_SZ = 38;
    writeTag(riff + pos, "phdr"); writeU32LE(riff + pos + 4, 5 * PHDR_REC_SZ); pos += 8;
    const(char)*[5] presetNames = ["Concert Grand", "Warm Brass", "String Ens", "Slap Bass", "EOP"];
    for (uint i = 0; i < 5; i++) {
        writeName20(riff + pos, presetNames[i]);
        writeU16LE(riff + pos + 20, cast(ushort)i);
        writeU16LE(riff + pos + 22, 0);
        writeU16LE(riff + pos + 24, cast(ushort)i); // 1 zone per preset
        writeU32LE(riff + pos + 26, 0);
        writeU32LE(riff + pos + 30, 0);
        writeU32LE(riff + pos + 34, 0);
        pos += PHDR_REC_SZ;
    }

    // 3b. pbag (5 records * 4 = 20 bytes)
    writeTag(riff + pos, "pbag"); writeU32LE(riff + pos + 4, 5 * 4); pos += 8;
    for (uint i = 0; i < 5; i++) {
        writeU16LE(riff + pos, cast(ushort)i);
        writeU16LE(riff + pos + 2, 0);
        pos += 4;
    }

    // 3c. pmod (1 terminal record * 10 = 10 bytes)
    writeTag(riff + pos, "pmod"); writeU32LE(riff + pos + 4, 10); pos += 8;
    memset(riff + pos, 0, 10); pos += 10;

    // 3d. pgen (4 Instrument gens + terminal = 5 * 4 = 20 bytes)
    writeTag(riff + pos, "pgen"); writeU32LE(riff + pos + 4, 5 * 4); pos += 8;
    for (uint i = 0; i < 4; i++) {
        writeU16LE(riff + pos, SF2Gen.Instrument);
        writeU16LE(riff + pos + 2, cast(ushort)i);
        pos += 4;
    }
    writeU32LE(riff + pos, 0); pos += 4;

    // 3e. inst (4 instruments + EOI = 5 * 22 = 110 bytes)
    enum uint INST_REC_SZ = 22;
    writeTag(riff + pos, "inst"); writeU32LE(riff + pos + 4, 5 * INST_REC_SZ); pos += 8;
    const(char)*[5] instNames = ["GrandInst", "BrassInst", "StringInst", "BassInst", "EOI"];
    for (uint i = 0; i < 5; i++) {
        writeName20(riff + pos, instNames[i]);
        writeU16LE(riff + pos + 20, cast(ushort)(i * 2)); // 2 velocity/key zones per inst
        pos += INST_REC_SZ;
    }

    // 3f. ibag (8 zones + terminal = 9 * 4 = 36 bytes)
    // Each zone has 6 generators and 1 modulator
    enum uint GENS_PER_ZONE = 11;
    writeTag(riff + pos, "ibag"); writeU32LE(riff + pos + 4, 9 * 4); pos += 8;
    for (uint i = 0; i < 9; i++) {
        writeU16LE(riff + pos, cast(ushort)(i * GENS_PER_ZONE));
        writeU16LE(riff + pos + 2, cast(ushort)i);
        pos += 4;
    }

    // 3g. imod (8 modulators + terminal = 9 * 10 = 90 bytes)
    // Modulator: MIDI CC1 (ModWheel, srcOper=0x0081) -> VibLfoToPitch (+120 cents) or InitialFilterFc
    writeTag(riff + pos, "imod"); writeU32LE(riff + pos + 4, 9 * 10); pos += 8;
    for (uint i = 0; i < 8; i++) {
        writeU16LE(riff + pos + 0, 0x0081); // CC1 Mod Wheel unipolar linear
        writeU16LE(riff + pos + 2, (i & 1) ? SF2Gen.InitialFilterFc : SF2Gen.VibLfoToPitch);
        writeU16LE(riff + pos + 4, (i & 1) ? cast(ushort)2400 : cast(ushort)85);
        writeU16LE(riff + pos + 6, 0);
        writeU16LE(riff + pos + 8, 0);
        pos += 10;
    }
    memset(riff + pos, 0, 10); pos += 10;

    // 3h. igen (8 zones * 11 gens + terminal = 89 * 4 = 356 bytes)
    writeTag(riff + pos, "igen"); writeU32LE(riff + pos + 4, (8 * GENS_PER_ZONE + 1) * 4); pos += 8;
    for (uint i = 0; i < 4; i++) {
        for (uint z = 0; z < 2; z++) {
            ushort velRange = (z == 0) ? cast(ushort)(0 | (79 << 8)) : cast(ushort)(80 | (127 << 8));
            short attTc = (i == 2) ? cast(short)-1200 : cast(short)-6500;  // Slow attack for strings
            short decTc = (i == 0) ? cast(short)500 : cast(short)-1000;
            short sustCb = (i == 0) ? cast(short)350 : cast(short)120;
            short relTc = (i == 2) ? cast(short)0 : cast(short)-1800;
            short filtFc = (z == 0) ? cast(short)9200 : cast(short)11800;
            short filtQ = (i == 1) ? cast(short)85 : cast(short)25;
            short panVal = (i == 0) ? cast(short)-150 : ((i == 1) ? cast(short)180 : cast(short)0);

            void emitG(ushort op, short amt) {
                writeU16LE(riff + pos, op);
                writeU16LE(riff + pos + 2, cast(ushort)amt);
                pos += 4;
            }
            emitG(SF2Gen.VelRange, cast(short)velRange);
            emitG(SF2Gen.AttackVolEnv, attTc);
            emitG(SF2Gen.HoldVolEnv, cast(short)-5000);
            emitG(SF2Gen.DecayVolEnv, decTc);
            emitG(SF2Gen.SustainVolEnv, sustCb);
            emitG(SF2Gen.ReleaseVolEnv, relTc);
            emitG(SF2Gen.InitialFilterFc, filtFc);
            emitG(SF2Gen.InitialFilterQ, filtQ);
            emitG(SF2Gen.Pan, panVal);
            emitG(SF2Gen.SampleModes, cast(short)1); // Continuous loop
            emitG(SF2Gen.SampleID, cast(short)i);
        }
    }
    writeU32LE(riff + pos, 0); pos += 4;

    // 3i. shdr (4 samples + EOS = 5 * 46 = 230 bytes)
    enum uint SHDR_REC_SZ = 46;
    writeTag(riff + pos, "shdr"); writeU32LE(riff + pos + 4, 5 * SHDR_REC_SZ); pos += 8;
    const(char)*[5] smpNames = ["Grand_F3", "Brass_F3", "Strings_F3", "Bass_F3", "EOS"];
    for (uint i = 0; i < 5; i++) {
        writeName20(riff + pos, smpNames[i]);
        if (i < 4) {
            uint base = i * (SAMPLE_LEN + 46);
            writeU32LE(riff + pos + 20, base);
            writeU32LE(riff + pos + 24, base + SAMPLE_LEN);
            writeU32LE(riff + pos + 28, base + 512);           // startLoop (after attack transient)
            writeU32LE(riff + pos + 32, base + 512 + 1024);    // endLoop (exact 4-cycle integer wrap)
            writeU32LE(riff + pos + 36, 44100);
            riff[pos + 40] = 53;                               // originalPitch = F3 (172.26 Hz)
            riff[pos + 41] = 0;
            writeU16LE(riff + pos + 42, 0);
            writeU16LE(riff + pos + 44, 1);                    // monoSample
        } else {
            memset(riff + pos + 20, 0, 26);
        }
        pos += SHDR_REC_SZ;
    }

    writeU32LE(riff + pdtaStart + 4, pos - pdtaStart - 8);
    writeTag(riff, "RIFF");
    writeU32LE(riff + 4, pos - 8);
    writeTag(riff + 8, "sfbk");

    bank.riffSizeBytes = pos;

    // 4. Now parse the RIFF 'sfbk' binary back into structured SoundFont2 records
    if (riff[0] != 'R' || riff[1] != 'I' || riff[8] != 's' || riff[9] != 'f') return false;
    uint cur = 12;
    const(ubyte)* phdrPtr = null; uint phdrCnt = 0;
    const(ubyte)* pbagPtr = null;
    const(ubyte)* pgenPtr = null;
    const(ubyte)* instPtr = null; uint instCnt = 0;
    const(ubyte)* ibagPtr = null;
    const(ubyte)* imodPtr = null;
    const(ubyte)* igenPtr = null;
    const(ubyte)* shdrPtr = null; uint shdrCnt = 0;

    while (cur + 8 <= pos) {
        uint cid = readU32LE(riff + cur);
        uint csz = readU32LE(riff + cur + 4);
        uint cbody = cur + 8;
        if (cbody + csz > pos) return false;

        if (riff[cur] == 'L' && riff[cur + 1] == 'I' && riff[cur + 2] == 'S' && riff[cur + 3] == 'T') {
            uint sub = cbody + 4;
            uint end = cbody + csz;
            while (sub + 8 <= end) {
                uint ssz = readU32LE(riff + sub + 4);
                uint sbody = sub + 8;
                if (riff[sub] == 's' && riff[sub + 1] == 'm' && riff[sub + 2] == 'p' && riff[sub + 3] == 'l') {
                    bank.smplPcm = cast(short*)(riff + sbody);
                    bank.smplCount = ssz / 2;
                } else if (riff[sub] == 'p' && riff[sub + 1] == 'h' && riff[sub + 2] == 'd' && riff[sub + 3] == 'r') {
                    phdrPtr = riff + sbody; phdrCnt = ssz / 38;
                } else if (riff[sub] == 'p' && riff[sub + 1] == 'b' && riff[sub + 2] == 'a' && riff[sub + 3] == 'g') {
                    pbagPtr = riff + sbody;
                } else if (riff[sub] == 'p' && riff[sub + 1] == 'g' && riff[sub + 2] == 'e' && riff[sub + 3] == 'n') {
                    pgenPtr = riff + sbody;
                } else if (riff[sub] == 'i' && riff[sub + 1] == 'n' && riff[sub + 2] == 's' && riff[sub + 3] == 't') {
                    instPtr = riff + sbody; instCnt = ssz / 22;
                } else if (riff[sub] == 'i' && riff[sub + 1] == 'b' && riff[sub + 2] == 'a' && riff[sub + 3] == 'g') {
                    ibagPtr = riff + sbody;
                } else if (riff[sub] == 'i' && riff[sub + 1] == 'm' && riff[sub + 2] == 'o' && riff[sub + 3] == 'd') {
                    imodPtr = riff + sbody;
                } else if (riff[sub] == 'i' && riff[sub + 1] == 'g' && riff[sub + 2] == 'e' && riff[sub + 3] == 'n') {
                    igenPtr = riff + sbody;
                } else if (riff[sub] == 's' && riff[sub + 1] == 'h' && riff[sub + 2] == 'd' && riff[sub + 3] == 'r') {
                    shdrPtr = riff + sbody; shdrCnt = ssz / 46;
                }
                sub = sbody + ssz + (ssz & 1);
            }
        }
        cur = cbody + csz + (csz & 1);
        cast(void)cid;
    }

    if (!bank.smplPcm || !phdrPtr || !pbagPtr || !pgenPtr || !instPtr || !ibagPtr || !imodPtr || !igenPtr || !shdrPtr) {
        return false;
    }

    bank.numSamples = (shdrCnt > 1) ? shdrCnt - 1 : 0;
    for (uint s = 0; s < bank.numSamples && s < 16; s++) {
        const(ubyte)* sp = shdrPtr + s * 46;
        memcpy(bank.samples[s].name.ptr, sp, 20);
        bank.samples[s].start = readU32LE(sp + 20);
        bank.samples[s].end = readU32LE(sp + 24);
        bank.samples[s].startLoop = readU32LE(sp + 28);
        bank.samples[s].endLoop = readU32LE(sp + 32);
        bank.samples[s].sampleRate = readU32LE(sp + 36);
        bank.samples[s].originalPitch = sp[40];
        bank.samples[s].pitchCorrection = cast(byte)sp[41];
        bank.samples[s].sampleLink = readU16LE(sp + 42);
        bank.samples[s].sampleType = readU16LE(sp + 44);
    }

    bank.numPresets = (phdrCnt > 1) ? phdrCnt - 1 : 0;
    for (uint p = 0; p < bank.numPresets && p < 8; p++) {
        const(ubyte)* pp = phdrPtr + p * 38;
        const(ubyte)* ppNext = phdrPtr + (p + 1) * 38;
        bank.presets[p].presetNum = readU16LE(pp + 20);
        bank.presets[p].bankNum = readU16LE(pp + 22);
        ushort bag0 = readU16LE(pp + 24);
        ushort bag1 = readU16LE(ppNext + 24);

        bank.presets[p].zoneStart = cast(ubyte)bank.numZones;
        for (ushort b = bag0; b < bag1; b++) {
            ushort g0 = readU16LE(pbagPtr + b * 4);
            ushort g1 = readU16LE(pbagPtr + (b + 1) * 4);
            short instId = -1;
            for (ushort g = g0; g < g1; g++) {
                ushort op = readU16LE(pgenPtr + g * 4);
                short amt = cast(short)readU16LE(pgenPtr + g * 4 + 2);
                if (op == SF2Gen.Instrument) instId = amt;
            }
            if (instId >= 0 && cast(uint)(instId + 1) < instCnt) {
                ushort ib0 = readU16LE(instPtr + instId * 22 + 20);
                ushort ib1 = readU16LE(instPtr + (instId + 1) * 22 + 20);
                for (ushort ib = ib0; ib < ib1 && bank.numZones < 32; ib++) {
                    SF2Zone* z = &bank.zones[bank.numZones++];
                    z.keyLo = 0; z.keyHi = 127;
                    z.velLo = 0; z.velHi = 127;
                    z.rootKey = -1;
                    z.initialFilterFc = 13500;
                    z.sustainVolEnv = 0;
                    z.delayVolEnv = -12000;
                    z.attackVolEnv = -12000;
                    z.holdVolEnv = -12000;
                    z.decayVolEnv = -12000;
                    z.releaseVolEnv = -12000;

                    ushort ig0 = readU16LE(ibagPtr + ib * 4);
                    ushort ig1 = readU16LE(ibagPtr + (ib + 1) * 4);
                    for (ushort ig = ig0; ig < ig1; ig++) {
                        ushort op = readU16LE(igenPtr + ig * 4);
                        short amt = cast(short)readU16LE(igenPtr + ig * 4 + 2);
                        switch (op) {
                            case SF2Gen.KeyRange:
                                z.keyLo = cast(ubyte)(amt & 0xff);
                                z.keyHi = cast(ubyte)((amt >> 8) & 0xff);
                                break;
                            case SF2Gen.VelRange:
                                z.velLo = cast(ubyte)(amt & 0xff);
                                z.velHi = cast(ubyte)((amt >> 8) & 0xff);
                                break;
                            case SF2Gen.AttackVolEnv: z.attackVolEnv = amt; break;
                            case SF2Gen.HoldVolEnv: z.holdVolEnv = amt; break;
                            case SF2Gen.DecayVolEnv: z.decayVolEnv = amt; break;
                            case SF2Gen.SustainVolEnv: z.sustainVolEnv = amt; break;
                            case SF2Gen.ReleaseVolEnv: z.releaseVolEnv = amt; break;
                            case SF2Gen.InitialFilterFc: z.initialFilterFc = amt; break;
                            case SF2Gen.InitialFilterQ: z.initialFilterQ = amt; break;
                            case SF2Gen.Pan: z.pan = amt; break;
                            case SF2Gen.SampleModes: z.sampleModes = amt; break;
                            case SF2Gen.SampleID: z.sampleId = amt; break;
                            default: break;
                        }
                    }

                    ushort im0 = readU16LE(ibagPtr + ib * 4 + 2);
                    ushort im1 = readU16LE(ibagPtr + (ib + 1) * 4 + 2);
                    for (ushort im = im0; im < im1 && z.numMods < 4; im++) {
                        const(ubyte)* mp = imodPtr + im * 10;
                        SF2Modulator* m = &z.mods[z.numMods++];
                        m.srcOper = readU16LE(mp + 0);
                        m.destOper = readU16LE(mp + 2);
                        m.amount = cast(short)readU16LE(mp + 4);
                        m.amtSrcOper = readU16LE(mp + 6);
                        m.transOper = readU16LE(mp + 8);
                    }
                }
            }
        }
        bank.presets[p].zoneCount = cast(ubyte)(bank.numZones - bank.presets[p].zoneStart);
    }

    return bank.numPresets >= 4 && bank.numZones >= 8;
}
