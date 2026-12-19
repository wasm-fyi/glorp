module main;

import isa;
import predictor;
import prf_rob;
import pipeline;
import programs;

@nogc nothrow:

__gshared GuestProgram gProg;
__gshared GoldenState  gGolden;
__gshared OooCore      gCore;

struct RunDigest {
    ulong regsHash;
    ulong memHash;
    CoreStats stats;
}

extern (C) ulong benchmark() {
    glorp_heap_reset();

    ulong totalCommits = 0;
    ulong totalCycles = 0;
    ulong totalFlushes = 0;
    ulong totalMispredicts = 0;
    ulong totalReclaims = 0;
    ulong totalStlForwards = 0;
    ulong totalBtbHits = 0;
    ulong totalRasHits = 0;
    ulong totalSpecBranches = 0;

    RunDigest[4] digests;

    for (uint pIdx = 0; pIdx < 4; pIdx++) {
        switch (pIdx) {
            case 0: buildBinarySearch(gProg); break;
            case 1: buildIndirectDispatch(gProg); break;
            case 2: buildLinkedListForwarding(gProg); break;
            case 3: buildPartitionSort(gProg); break;
            default: break;
        }

        runGoldenOracle(gGolden, gProg.code.ptr, gProg.count, gProg.initMem.ptr, 500_000UL);
        if (!gGolden.halted || gGolden.timedOut) {
            return 0xDEAD_0001_0000_0000UL | pIdx;
        }

        gCore.run(gProg.code.ptr, gProg.count, gProg.initMem.ptr, 500_000UL);
        if (!gCore.coreHalted || gCore.timedOut) {
            return 0xDEAD_0002_0000_0000UL | pIdx;
        }

        // Strict PRF & queue drain invariants
        if (gCore.prf.freeCount() != FREE_LIST_SIZE) {
            return 0xDEAD_0003_0000_0000UL | (cast(ulong)pIdx << 16) | gCore.prf.freeCount();
        }
        if (gCore.robCount != 0 || gCore.bobCount != 0 || gCore.lqCount != 0 || gCore.sqCount != 0 || gCore.decCount != 0) {
            return 0xDEAD_0004_0000_0000UL | pIdx;
        }
        for (uint r = 0; r < NUM_ARCH_REGS; r++) {
            if (gCore.prf.specRat[r] != gCore.prf.archRat[r]) {
                return 0xDEAD_0005_0000_0000UL | (cast(ulong)pIdx << 16) | r;
            }
        }
        if (gCore.prf.archRat[0] != 0 || gCore.prf.data[0] != 0) {
            return 0xDEAD_0005_0001_0000UL | pIdx;
        }

        ulong[NUM_ARCH_REGS] oooRegs;
        gCore.readArchRegs(oooRegs.ptr);
        for (uint r = 0; r < NUM_ARCH_REGS; r++) {
            if (oooRegs[r] != gGolden.regs[r]) {
                return 0xDEAD_0006_0000_0000UL | (cast(ulong)pIdx << 16) | r;
            }
        }

        if (memcmp(gCore.mem.ptr, gGolden.mem.ptr, GUEST_MEM_SIZE) != 0) {
            return 0xDEAD_0007_0000_0000UL | pIdx;
        }

        if (gCore.stats.commits != gGolden.insns) {
            return 0xDEAD_0008_0000_0000UL | pIdx;
        }

        if (pIdx == 3 && oooRegs[11] != 1UL) {
            return 0xDEAD_0009_0000_0000UL;
        }

        digests[pIdx].regsHash = XXH64(oooRegs.ptr, oooRegs.sizeof, 0x9E37_79B9_7F4A_7C15UL ^ pIdx);
        digests[pIdx].memHash = XXH64(gCore.mem.ptr, GUEST_MEM_SIZE, 0xC2B2_AE3D_27D4_EB4FUL ^ pIdx);
        digests[pIdx].stats = gCore.stats;

        totalCommits += gCore.stats.commits;
        totalCycles += gCore.stats.cycles;
        totalFlushes += gCore.stats.flushes;
        totalMispredicts += gCore.stats.mispredicts;
        totalReclaims += gCore.stats.prfReclaims;
        totalStlForwards += gCore.stats.stlForwards;
        totalBtbHits += gCore.stats.btbHits;
        totalRasHits += gCore.stats.rasHits;
        totalSpecBranches += gCore.stats.specBranches;
    }

    // Confirm all speculative microarchitectural mechanisms actively fired
    if (totalCommits == 0 || totalCycles == 0 || totalFlushes == 0 ||
        totalMispredicts == 0 || totalReclaims == 0 || totalStlForwards == 0 ||
        totalBtbHits == 0 || totalRasHits == 0 || totalSpecBranches == 0)
    {
        return 0xDEAD_000A_0000_0000UL;
    }

    ulong[10] summary;
    summary[0] = totalCommits;
    summary[1] = totalCycles;
    summary[2] = totalFlushes;
    summary[3] = totalMispredicts;
    summary[4] = totalReclaims;
    summary[5] = totalStlForwards;
    summary[6] = totalBtbHits;
    summary[7] = totalRasHits;
    summary[8] = totalSpecBranches;
    summary[9] = cast(ulong)size_t.sizeof;

    ulong h1 = XXH64(digests.ptr, digests.sizeof, 0x517C_C1B7_2722_0A95UL);
    ulong h2 = XXH64(summary.ptr, summary.sizeof, h1);
    return h2;
}
