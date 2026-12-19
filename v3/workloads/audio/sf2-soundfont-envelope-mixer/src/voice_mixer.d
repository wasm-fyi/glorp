module voice_mixer;

import sf2_types;

extern(C):

float sf2_bh64_step_dahdsr(void* vptr);
float sf2_bh64_read_sample_looped(const(short)* pcmPtr, double pos, int startLoop, int endLoop, int loopMode);

float expf(float x);
float powf(float x, float y);
float sinf(float x);
float cosf(float x);
float sqrtf(float x);
void* memset(void* dst, int c, size_t n);

private float exp2f_det(float x) {
    return expf(x * 0.6931471805599453f);
}

enum int MAX_VOICES = 24;
enum int BLOCK_SIZE = 64;
enum int NUM_BLOCKS = 48;
enum float MIX_SR = 44100.0f;

// Exact memory layout shared with sf2_bh64_step_dahdsr in src/sf2_bh64.wat!
struct DahdsrEnv {
    int stage;         // +0
    int remSamples;    // +4
    float level;       // +8
    float delta;       // +12
    float sustainLvl;  // +16
    int holdLen;       // +20
    int decayLen;      // +24
    int releaseLen;    // +28
}

struct Voice {
    DahdsrEnv env;
    double samplePos;
    double phaseInc;
    uint sampleStart;
    uint sampleEnd;
    int startLoop;
    int endLoop;
    int loopMode;
    float panL;
    float panR;
    float baseFcHz;
    float qFactor;
    float lfoPhase;
    float vibModCents;
    float filtModCents;
    // Biquad low-pass filter state
    float z1;
    float z2;
    ubyte key;
    ubyte velocity;
    ushort preset;
    uint age;
}

struct MixerEngine {
    Voice[MAX_VOICES] voices;
    uint tickCounter;
    float modWheel01;
    float[BLOCK_SIZE * 2] mixScratch;
    uint notesTriggered;
    uint loopWraps;
    float peakAbs;
}

private float timecentsToSec(short tc) {
    if (tc <= -11900) return 0.001f;
    return exp2f_det(cast(float)tc / 1200.0f);
}

private float centsToHz(float cents) {
    return 8.1757989156f * exp2f_det(cents / 1200.0f);
}

private float centibelsToGain(short cb) {
    if (cb <= 0) return 1.0f;
    if (cb >= 960) return 0.0f;
    return powf(10.0f, -cast(float)cb / 200.0f);
}

private void triggerNote(MixerEngine* eng, const(SF2ParsedBank)* bank, ushort presetIdx, ubyte key, ubyte vel) {
    if (presetIdx >= bank.numPresets) return;
    const(SF2Preset)* pr = &bank.presets[presetIdx];

    for (uint zi = 0; zi < pr.zoneCount; zi++) {
        const(SF2Zone)* z = &bank.zones[pr.zoneStart + zi];
        if (key < z.keyLo || key > z.keyHi || vel < z.velLo || vel > z.velHi) continue;
        if (z.sampleId < 0 || cast(uint)z.sampleId >= bank.numSamples) continue;

        // Find idle voice or steal oldest voice
        int slot = -1;
        uint oldestAge = 0;
        int oldestSlot = 0;
        for (int v = 0; v < MAX_VOICES; v++) {
            if (eng.voices[v].env.stage == 0) {
                slot = v;
                break;
            }
            if (eng.voices[v].age >= oldestAge) {
                oldestAge = eng.voices[v].age;
                oldestSlot = v;
            }
        }
        if (slot < 0) slot = oldestSlot;

        Voice* vc = &eng.voices[slot];
        memset(vc, 0, Voice.sizeof);

        const(SF2SampleHeader)* sh = &bank.samples[z.sampleId];
        int root = (z.rootKey >= 0) ? z.rootKey : cast(int)sh.originalPitch;
        float semi = cast(float)(cast(int)key - root) + cast(float)z.coarseTune + cast(float)z.fineTune * 0.01f;

        vc.sampleStart = sh.start;
        vc.sampleEnd = sh.end;
        vc.startLoop = cast(int)(sh.startLoop - sh.start);
        vc.endLoop = cast(int)(sh.endLoop - sh.start);
        vc.loopMode = z.sampleModes;
        vc.samplePos = 1.0;
        vc.phaseInc = cast(double)(cast(float)sh.sampleRate / MIX_SR) * cast(double)exp2f_det(semi / 12.0f);

        // DAHDSR initialization
        int attSamp = cast(int)(timecentsToSec(z.attackVolEnv) * MIX_SR);
        if (attSamp < 4) attSamp = 4;
        int holdSamp = cast(int)(timecentsToSec(z.holdVolEnv) * MIX_SR);
        if (holdSamp < 2) holdSamp = 2;
        int decSamp = cast(int)(timecentsToSec(z.decayVolEnv) * MIX_SR);
        if (decSamp < 8) decSamp = 8;
        int relSamp = cast(int)(timecentsToSec(z.releaseVolEnv) * MIX_SR);
        if (relSamp < 8) relSamp = 8;

        vc.env.stage = 2; // Start in Attack
        vc.env.remSamples = attSamp;
        vc.env.level = 0.0f;
        vc.env.delta = 1.0f / cast(float)attSamp;
        vc.env.sustainLvl = centibelsToGain(z.sustainVolEnv);
        vc.env.holdLen = holdSamp;
        vc.env.decayLen = decSamp;
        vc.env.releaseLen = relSamp;

        // Modulator evaluation from MIDI CC1 ModWheel
        vc.vibModCents = 0.0f;
        vc.filtModCents = 0.0f;
        for (ubyte m = 0; m < z.numMods; m++) {
            const(SF2Modulator)* mod = &z.mods[m];
            if ((mod.srcOper & 0x7f) == 1) { // CC1
                if (mod.destOper == SF2Gen.VibLfoToPitch) vc.vibModCents += cast(float)mod.amount;
                if (mod.destOper == SF2Gen.InitialFilterFc) vc.filtModCents += cast(float)mod.amount;
            }
        }

        // Equal-power stereo panning + velocity gain
        float velGain = (cast(float)vel / 127.0f) * (cast(float)vel / 127.0f) * 0.35f;
        float pan01 = (cast(float)z.pan + 500.0f) / 1000.0f;
        if (pan01 < 0.0f) pan01 = 0.0f;
        if (pan01 > 1.0f) pan01 = 1.0f;
        float angle = pan01 * 1.57079632679f;
        vc.panL = cosf(angle) * velGain;
        vc.panR = sinf(angle) * velGain;

        vc.baseFcHz = centsToHz(cast(float)z.initialFilterFc);
        vc.qFactor = 0.707f + centibelsToGain(cast(short)-z.initialFilterQ) * 0.5f;
        vc.key = key;
        vc.velocity = vel;
        vc.preset = presetIdx;
        vc.age = ++eng.tickCounter;
        eng.notesTriggered++;
    }
}

private void releaseNote(MixerEngine* eng, ushort presetIdx, ubyte key) {
    for (int v = 0; v < MAX_VOICES; v++) {
        Voice* vc = &eng.voices[v];
        if (vc.env.stage != 0 && vc.env.stage != 6 && vc.preset == presetIdx && vc.key == key) {
            vc.env.stage = 6;
            vc.env.remSamples = vc.env.releaseLen;
            vc.env.delta = -vc.env.level / cast(float)vc.env.releaseLen;
        }
    }
}

ulong runSoundFontSequence(const(SF2ParsedBank)* bank) {
    MixerEngine eng;
    memset(&eng, 0, MixerEngine.sizeof);

    ulong pcmHash = 14695981039346656037UL;
    double stereoSq = 0.0;

    for (int blk = 0; blk < NUM_BLOCKS; blk++) {
        // Sweep MIDI CC1 ModWheel across the performance
        eng.modWheel01 = 0.5f + 0.45f * sinf(cast(float)blk * 0.25f);

        // Deterministic multi-instrument MIDI score
        if (blk == 0) {
            triggerNote(&eng, bank, 0, 60, 105); // Piano C4
            triggerNote(&eng, bank, 0, 64, 95);  // Piano E4
            triggerNote(&eng, bank, 0, 67, 98);  // Piano G4
            triggerNote(&eng, bank, 3, 36, 112); // Slap Bass C2
        } else if (blk == 8) {
            triggerNote(&eng, bank, 1, 72, 115); // Brass C5
            triggerNote(&eng, bank, 2, 55, 88);  // Strings G3
            triggerNote(&eng, bank, 2, 59, 86);  // Strings B3
        } else if (blk == 16) {
            releaseNote(&eng, 0, 60);
            releaseNote(&eng, 0, 64);
            triggerNote(&eng, bank, 0, 65, 110); // Piano F4
            triggerNote(&eng, bank, 0, 69, 102); // Piano A4
            triggerNote(&eng, bank, 3, 41, 118); // Slap Bass F2
        } else if (blk == 26) {
            releaseNote(&eng, 1, 72);
            triggerNote(&eng, bank, 1, 74, 120); // Brass D5
            triggerNote(&eng, bank, 1, 79, 110); // Brass G5
        } else if (blk == 36) {
            releaseNote(&eng, 0, 65);
            releaseNote(&eng, 0, 67);
            releaseNote(&eng, 0, 69);
            releaseNote(&eng, 3, 41);
            triggerNote(&eng, bank, 2, 60, 100); // Strings C4
        }

        memset(eng.mixScratch.ptr, 0, eng.mixScratch.sizeof);

        for (int v = 0; v < MAX_VOICES; v++) {
            Voice* vc = &eng.voices[v];
            if (vc.env.stage == 0) continue;

            const(short)* smpBase = bank.smplPcm + vc.sampleStart;

            // Update 2-pole resonant low-pass filter coefficients per block using CC1 modulator
            float modFc = vc.baseFcHz * exp2f_det((vc.filtModCents * eng.modWheel01) / 1200.0f);
            if (modFc > 18000.0f) modFc = 18000.0f;
            if (modFc < 120.0f) modFc = 120.0f;
            float w0 = 6.28318530718f * modFc / MIX_SR;
            float cosW = cosf(w0);
            float alpha = sinf(w0) / (2.0f * vc.qFactor);
            float invA0 = 1.0f / (1.0f + alpha);
            float b1 = (1.0f - cosW) * invA0;
            float b0 = 0.5f * b1;
            float a1 = (-2.0f * cosW) * invA0;
            float a2 = (1.0f - alpha) * invA0;

            for (int n = 0; n < BLOCK_SIZE; n++) {
                float envLvl = sf2_bh64_step_dahdsr(&vc.env);
                if (vc.env.stage == 0) break;

                float raw = sf2_bh64_read_sample_looped(
                    smpBase, vc.samplePos, vc.startLoop, vc.endLoop, vc.loopMode
                );

                // Resonant biquad filter (DF-II transposed)
                float filt = b0 * raw + vc.z1;
                vc.z1 = b1 * raw - a1 * filt + vc.z2;
                vc.z2 = b0 * raw - a2 * filt;

                float outSamp = filt * envLvl;
                eng.mixScratch[2 * n] += outSamp * vc.panL;
                eng.mixScratch[2 * n + 1] += outSamp * vc.panR;

                // Vibrato LFO pitch modulation
                vc.lfoPhase += 5.5f / MIX_SR;
                if (vc.lfoPhase >= 1.0f) vc.lfoPhase -= 1.0f;
                float lfoVal = sinf(6.28318530718f * vc.lfoPhase);
                float vibRatio = 1.0f + (vc.vibModCents * eng.modWheel01 * lfoVal) * 0.0005776f;
                vc.samplePos += vc.phaseInc * cast(double)vibRatio;

                if (vc.loopMode != 0 && vc.samplePos >= cast(double)vc.endLoop) {
                    vc.samplePos -= cast(double)(vc.endLoop - vc.startLoop);
                    eng.loopWraps++;
                } else if (vc.samplePos >= cast(double)(vc.sampleEnd - vc.sampleStart - 3)) {
                    vc.env.stage = 0;
                    break;
                }
            }
        }

        for (int n = 0; n < BLOCK_SIZE * 2; n++) {
            float y = eng.mixScratch[n];
            float ay = (y < 0.0f) ? -y : y;
            if (ay > eng.peakAbs) eng.peakAbs = ay;
            stereoSq += cast(double)(y * y);
            long q = cast(long)(y * 32768.0f);
            pcmHash = (pcmHash ^ cast(ulong)q) * 1099511628211UL;
        }
    }

    if (eng.notesTriggered < 8 || eng.loopWraps == 0 || eng.peakAbs < 0.05f || stereoSq <= 0.0) {
        return 0UL;
    }

    pcmHash = (pcmHash ^ cast(ulong)eng.notesTriggered) * 1099511628211UL;
    pcmHash = (pcmHash ^ cast(ulong)eng.loopWraps) * 1099511628211UL;
    pcmHash = (pcmHash ^ cast(ulong)cast(long)(eng.peakAbs * 10000.0f)) * 1099511628211UL;
    return pcmHash;
}
