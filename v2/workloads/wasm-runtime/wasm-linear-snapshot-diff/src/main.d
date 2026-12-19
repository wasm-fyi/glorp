module main;

import simd_diff;
import snapshot;

extern(C) @nogc nothrow:

private int signExtByte(ubyte b) {
    return cast(int)cast(byte)b;
}

ulong benchmark() {
    resetGuestMemory(0x517CC1B727220A95UL);

    ulong[NUM_PAGES] baseHashes;
    for (size_t p = 0; p < NUM_PAGES; p++) {
        baseHashes[p] = g_shadowHashes[p];
    }

    ulong acc = 14695981039346656037UL;

    // Run 3 multi-step checkpoint & rollback cycles
    for (uint round = 0; round < 3; round++) {
        mutateGuestStep(round * 2 + 1, 0xA5A5123456789AB0UL + round);
        if (!captureCheckpoint(0)) return 0xDEAD0001UL;

        mutateGuestStep(round * 2 + 2, 0xDEADBEEF00001111UL + round);
        if (!captureCheckpoint(1)) return 0xDEAD0002UL;

        ulong[NUM_PAGES] cp1Hashes;
        for (size_t p = 0; p < NUM_PAGES; p++) {
            cp1Hashes[p] = g_checkpoints[1].pageHashes[p];
        }

        // Rollback slot 1 -> back to checkpoint 0
        if (!rollbackCheckpoint(1)) return 0xDEAD0003UL;
        for (size_t p = 0; p < NUM_PAGES; p++) {
            if (hashPage64kSimd(g_guestMem.ptr + p * WASM_PAGE_BYTES) != g_checkpoints[0].pageHashes[p]) {
                return 0xDEAD0004UL;
            }
        }

        // Rollback slot 0 -> back to baseHashes (or previous round's base)
        if (!rollbackCheckpoint(0)) return 0xDEAD0005UL;
        for (size_t p = 0; p < NUM_PAGES; p++) {
            ulong h = hashPage64kSimd(g_guestMem.ptr + p * WASM_PAGE_BYTES);
            if (h != baseHashes[p]) return 0xDEAD0006UL;
            acc = (acc ^ h) * 1099511628211UL;
        }

        for (uint s = 0; s < 2; s++) {
            acc = (acc ^ g_checkpoints[s].numDirty) * 1099511628211UL;
            for (uint i = 0; i < g_checkpoints[s].numDirty; i++) {
                const ent = &g_checkpoints[s].entries[i];
                acc = (acc ^ ent.rleLen ^ ent.newHash) * 1099511628211UL;
                acc ^= cast(ulong)cast(long)signExtByte(g_deltaArena[ent.rleOffset]);
            }
        }
        acc ^= cp1Hashes[round % NUM_PAGES];
        g_deltaCursor = 0;
    }

    return acc;
}
