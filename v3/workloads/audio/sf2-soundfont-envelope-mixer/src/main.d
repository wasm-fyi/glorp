module main;

import sf2_types;
import sf2_bank;
import voice_mixer;

extern(C):

void glorp_heap_reset();
ulong XXH64(const(void)* input, size_t length, ulong seed);

ulong benchmark() {
    glorp_heap_reset();

    SF2ParsedBank bank;
    if (!buildAndParseSF2Bank(&bank)) {
        return 0UL;
    }

    ulong mixHash = runSoundFontSequence(&bank);
    if (mixHash == 0UL) return 0UL;

    ulong bankHash = XXH64(bank.smplPcm, cast(size_t)(bank.smplCount * 2), 0x5F2B4A4BUL);
    ulong h = mixHash ^ bankHash;
    h = (h ^ cast(ulong)bank.riffSizeBytes) * 1099511628211UL;
    h = (h ^ cast(ulong)bank.numZones) * 1099511628211UL;
    return h;
}
