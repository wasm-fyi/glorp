module main;

import types;
import levels;
import precompute;
import solver;

// Global solver workspace (reset cleanly at the start of every benchmark() call)
private __gshared SolverContext g_ctx;
private __gshared Level g_level;

extern(C) ulong benchmark() @nogc nothrow {
    g_ctx.tt.resetAll();

    ulong checksum = 0xcbf29ce484222325UL;
    ulong totalNodes = 0;
    ulong totalPushes = 0;
    ulong totalMacros = 0;
    ulong totalDeadlocks = 0;

    for (int i = 0; i < NUM_LEVELS; i++) {
        if (!parseLevel(i, LEVEL_MAPS[i], g_level)) {
            return 0xDEAD000000000000UL | cast(ulong)i;
        }
        precomputeLevel(g_level);

        SolveStats st;
        solveLevel(g_level, g_ctx, st);
        if (!st.solved || !st.verified) {
            return 0xDEAD100000000000UL | (cast(ulong)i << 8) | (st.solved ? 1UL : 0UL);
        }

        totalNodes += st.nodes;
        totalPushes += cast(ulong)st.optimalPushes;
        totalMacros += st.tunnelMacros;
        totalDeadlocks += st.deadSimple + st.deadFreeze + st.deadCorral + st.deadHungarian;

        checksum = mix64(checksum, cast(ulong)i);
        checksum = mix64(checksum, cast(ulong)st.optimalPushes);
        checksum = mix64(checksum, cast(ulong)st.solutionSteps);
        checksum = mix64(checksum, st.solutionHash);
        checksum = mix64(checksum, st.nodes);
    }

    checksum = mix64(checksum, totalPushes);
    checksum = mix64(checksum, totalNodes);
    checksum = mix64(checksum, totalMacros);
    checksum = mix64(checksum, totalDeadlocks);
    return checksum;
}
