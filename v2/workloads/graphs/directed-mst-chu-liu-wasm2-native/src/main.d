module main;

import types;
import chu_liu;
import verify_arb;
import graph_gen;

@nogc nothrow:

__gshared ChuLiuWorkspace gWs = void;

extern(C) ulong benchmark() {
    ulong acc = fnvInit();

    for (int inst = 0; inst < 6; ++inst) {
        ulong seed = 0x9182736455aabbccUL ^ (cast(ulong)inst * 0x9e3779b97f4a7c15UL);
        if (inst == 0) {
            buildRingOfCliques(gWs, 32, 16, seed);
        } else if (inst == 1) {
            buildRingOfCliques(gWs, 64, 24, seed);
        } else if (inst == 2) {
            buildAsymmetricGridGraph(gWs, 32, 32, seed);
        } else if (inst == 3) {
            buildAsymmetricGridGraph(gWs, 48, 48, seed);
        } else if (inst == 4) {
            buildScaleFreeDigraph(gWs, 1024, 12, seed);
        } else {
            buildScaleFreeDigraph(gWs, 2048, 10, seed);
        }

        long totalWeight = 0;
        int cycles = 0;
        int merges = 0;
        solveChuLiu(gWs, totalWeight, cycles, merges);

        ArbResult ar = verifyArborescence(gWs, totalWeight, cycles, merges);
        if (!ar.verified) return 0UL;
        acc = fnvMix(acc, cast(ulong)ar.totalWeight);
        acc = fnvMix(acc, cast(ulong)ar.cyclesContracted);
        acc = fnvMix(acc, cast(ulong)ar.heapMerges);
        acc = fnvMix(acc, cast(ulong)ar.reachableCount);
        acc = fnvMix(acc, ar.verified ? 1UL : 0UL);
        acc = fnvMix(acc, ar.treeDigest);
    }

    return acc;
}
