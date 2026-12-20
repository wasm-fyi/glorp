module sf2_types;

extern(C):

enum SF2Gen : ushort {
    StartAddrsOffset      = 0,
    EndAddrsOffset        = 1,
    StartloopAddrsOffset  = 2,
    EndloopAddrsOffset    = 3,
    ModLfoToPitch         = 5,
    VibLfoToPitch         = 6,
    ModEnvToPitch         = 7,
    InitialFilterFc       = 8,
    InitialFilterQ        = 9,
    ModLfoToFilterFc      = 10,
    ModEnvToFilterFc      = 11,
    ModLfoToVolume        = 13,
    ChorusEffectsSend     = 15,
    ReverbEffectsSend     = 16,
    Pan                   = 17,
    DelayModLfo           = 21,
    FreqModLfo            = 22,
    DelayVibLfo           = 23,
    FreqVibLfo            = 24,
    DelayVolEnv           = 33,
    AttackVolEnv          = 34,
    HoldVolEnv            = 35,
    DecayVolEnv           = 36,
    SustainVolEnv         = 37,
    ReleaseVolEnv         = 38,
    DelayModEnv           = 25,
    AttackModEnv          = 26,
    HoldModEnv            = 27,
    DecayModEnv           = 28,
    SustainModEnv         = 29,
    ReleaseModEnv         = 30,
    Instrument            = 41,
    KeyRange              = 43,
    VelRange              = 44,
    InitialAttenuation    = 48,
    CoarseTune            = 51,
    FineTune              = 52,
    SampleID              = 53,
    SampleModes           = 54,
    ScaleTuning           = 56,
    OverridingRootKey     = 58,
}

struct SF2PresetHeader {
    char[20] name;
    ushort preset;
    ushort bank;
    ushort bagNdx;
    uint library;
    uint genre;
    uint morphology;
}

struct SF2Bag {
    ushort genNdx;
    ushort modNdx;
}

struct SF2ModList {
    ushort srcOper;
    ushort destOper;
    short modAmount;
    ushort amtSrcOper;
    ushort transOper;
}

struct SF2GenList {
    ushort oper;
    short amount;
}

struct SF2Inst {
    char[20] name;
    ushort bagNdx;
}

struct SF2SampleHeader {
    char[20] name;
    uint start;
    uint end;
    uint startLoop;
    uint endLoop;
    uint sampleRate;
    ubyte originalPitch;
    byte pitchCorrection;
    ushort sampleLink;
    ushort sampleType;
}

struct SF2Modulator {
    ushort srcOper;
    ushort destOper;
    short amount;
    ushort amtSrcOper;
    ushort transOper;
}

struct SF2Zone {
    ubyte keyLo;
    ubyte keyHi;
    ubyte velLo;
    ubyte velHi;
    short sampleId;
    short instId;
    short rootKey;
    short coarseTune;
    short fineTune;
    short sampleModes;
    short initialFilterFc;   // cents (1500..13500)
    short initialFilterQ;    // centibels
    short initialAtten;      // centibels
    short pan;               // -500..500
    short delayVolEnv;       // timecents
    short attackVolEnv;
    short holdVolEnv;
    short decayVolEnv;
    short sustainVolEnv;     // 0..1000 centibels
    short releaseVolEnv;
    short modEnvToFilterFc;  // cents
    short vibLfoToPitch;     // cents
    short chorusSend;        // 0..1000
    short reverbSend;        // 0..1000
    SF2Modulator[4] mods;
    ubyte numMods;
}

struct SF2Preset {
    ushort presetNum;
    ushort bankNum;
    ubyte zoneStart;
    ubyte zoneCount;
}

struct SF2ParsedBank {
    short* smplPcm;
    uint smplCount;
    SF2SampleHeader[16] samples;
    uint numSamples;
    SF2Preset[8] presets;
    uint numPresets;
    SF2Zone[32] zones;
    uint numZones;
    uint riffSizeBytes;
}
