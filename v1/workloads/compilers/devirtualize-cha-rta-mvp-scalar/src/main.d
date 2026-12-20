module main;

import hierarchy;
import analysis;
import corpus;

extern(C) @nogc nothrow:

__gshared Program g_progOrig;
__gshared Program g_progOpt;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong verifyKat() {
    DevirtStats st = DevirtStats(0, 0, 0, 0, 0, 0, 0, 0);

    // 1. Widget hierarchy: RTA must strictly improve over CHA & match dispatch trace
    buildWidgetHierarchy(&g_progOrig);
    finalizeHierarchy(&g_progOrig);
    g_progOpt = g_progOrig; // bulk-memory struct copy

    ulong tracePre = simulateDispatchTrace(&g_progOrig);
    runCHA(&g_progOrig, &st);
    runRTAAndDevirtualize(&g_progOpt, &st);
    ulong tracePost = simulateDispatchTrace(&g_progOpt);

    if (tracePre != tracePost) return 0xDEAD0001UL;
    if (st.rtaMonomorphic <= st.chaMonomorphic) return 0xDEAD0002UL;
    if (st.liveMethodsRta >= st.liveMethodsCha) return 0xDEAD0003UL;

    // 2. Compiler AST/Pass hierarchy
    st = DevirtStats(0, 0, 0, 0, 0, 0, 0, 0);
    buildCompilerAstHierarchy(&g_progOrig);
    finalizeHierarchy(&g_progOrig);
    g_progOpt = g_progOrig;

    ulong astPre = simulateDispatchTrace(&g_progOrig);
    runCHA(&g_progOrig, &st);
    runRTAAndDevirtualize(&g_progOpt, &st);
    ulong astPost = simulateDispatchTrace(&g_progOpt);

    if (astPre != astPost) return 0xDEAD0004UL;
    if (st.rtaMonomorphic < 3) return 0xDEAD0005UL;

    return 0;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325UL;

    for (uint pass = 0; pass < 4; pass++) {
        // Widget & AST hierarchies
        for (uint kind = 0; kind < 2; kind++) {
            if (kind == 0) buildWidgetHierarchy(&g_progOrig);
            else buildCompilerAstHierarchy(&g_progOrig);
            finalizeHierarchy(&g_progOrig);
            g_progOpt = g_progOrig;

            DevirtStats st = DevirtStats(0, 0, 0, 0, 0, 0, 0, 0);
            ulong t0 = simulateDispatchTrace(&g_progOrig);
            runCHA(&g_progOrig, &st);
            runRTAAndDevirtualize(&g_progOpt, &st);
            ulong t1 = simulateDispatchTrace(&g_progOpt);
            if (t0 != t1) return 0xDEAD0010UL + kind;

            h = fnv1a64(h, t1);
            h = fnv1a64(h, st.chaMonomorphic);
            h = fnv1a64(h, st.rtaMonomorphic);
            h = fnv1a64(h, st.rtaPic2);
            h = fnv1a64(h, st.liveMethodsRta);
            h = fnv1a64(h, st.instantiatedMask);
        }

        // Procedural 32-class hierarchies
        for (uint g = 0; g < 8; g++) {
            buildProceduralHierarchy(&g_progOrig, pass * 16 + g + 1);
            g_progOpt = g_progOrig;

            DevirtStats st = DevirtStats(0, 0, 0, 0, 0, 0, 0, 0);
            ulong t0 = simulateDispatchTrace(&g_progOrig);
            runCHA(&g_progOrig, &st);
            runRTAAndDevirtualize(&g_progOpt, &st);
            ulong t1 = simulateDispatchTrace(&g_progOpt);
            if (t0 != t1) return 0xDEAD0020UL + g;

            h = fnv1a64(h, t1);
            h = fnv1a64(h, st.totalVirtualSites);
            h = fnv1a64(h, st.chaMonomorphic);
            h = fnv1a64(h, st.rtaMonomorphic);
            h = fnv1a64(h, st.rtaPic2);
            h = fnv1a64(h, st.liveMethodsCha);
            h = fnv1a64(h, st.liveMethodsRta);
            h = fnv1a64(h, st.instantiatedMask);
        }
    }

    return h;
}
