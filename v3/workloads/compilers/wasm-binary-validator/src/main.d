module main;

import wasm3_types;
import corpus;
import validator;

extern(C) uint benchmark() nothrow @nogc {
    glorp_heap_reset();

    enum uint MAX_MODS = 36;
    ModuleBuf* mods = cast(ModuleBuf*)glorp_malloc(ModuleBuf.sizeof * MAX_MODS);
    uint nMods = buildValidationCorpus(mods, MAX_MODS);

    ulong acc = 0x9e3779b97f4a7c15UL;
    uint mismatch = 0;

    for (uint i = 0; i < nMods; i++) {
        ulong digest = 0;
        int rc = validateWasm3Module(mods[i].data, mods[i].len, digest);
        if (rc != mods[i].expected_rc) {
            mismatch |= (1u << (i & 31));
        }
        int diag = rt_last_diag();
        ulong[3] pkt = [digest, cast(ulong)(cast(long)rc), cast(ulong)(cast(long)diag)];
        acc ^= XXH64(pkt.ptr, pkt.sizeof, acc ^ cast(ulong)i);
    }

    if (mismatch != 0) {
        return 0xBAD00000u | (mismatch & 0xFFFFFu);
    }
    return cast(uint)(acc ^ (acc >> 32));
}
