module main;

import types;
import relations;
import polonius;
import corpus;

extern(C) @nogc nothrow:

__gshared PoloniusInput g_input;
__gshared PoloniusState g_state;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong verifyKat() {
    // 1. Problem Case #3: must produce 0 borrow errors and 0 move errors
    buildProblemCase3(&g_input);
    SolveResult r0 = runPolonius(&g_input, &g_state);
    if (r0.borrowErrors != 0 || r0.moveErrors != 0) return 0xDEAD0001UL;

    // 2. Aliasing violation across branch: must produce >= 1 borrow error at (L0, P4)
    buildAliasingViolation(&g_input);
    SolveResult r1 = runPolonius(&g_input, &g_state);
    if (r1.borrowErrors == 0) return 0xDEAD0002UL;
    bool foundL0P4 = false;
    for (uint i = 0; i < g_state.numBorrowErrors; i++) {
        if (g_state.borrowErrorList[i].id == 0 && g_state.borrowErrorList[i].point == 4) {
            foundL0P4 = true;
        }
    }
    if (!foundL0P4) return 0xDEAD0003UL;

    // 3. Loop reborrow with kill-on-reassignment: must produce 0 borrow errors
    buildLoopReborrowWithKill(&g_input);
    SolveResult r2 = runPolonius(&g_input, &g_state);
    if (r2.borrowErrors != 0) return 0xDEAD0004UL;

    // 4. Partial struct move across diamond: un-reinitialized must report moveError(path=1, point=5)
    buildPartialStructMove(&g_input, false);
    SolveResult r3 = runPolonius(&g_input, &g_state);
    if (r3.moveErrors != 1) return 0xDEAD0005UL;
    if (g_state.moveErrorList[0].id != 1 || g_state.moveErrorList[0].point != 5) return 0xDEAD0006UL;

    // 5. Partial struct move WITH re-init before join: 0 move errors
    buildPartialStructMove(&g_input, true);
    SolveResult r4 = runPolonius(&g_input, &g_state);
    if (r4.moveErrors != 0) return 0xDEAD0007UL;

    return 0;
}

ulong benchmark() {
    ulong err = verifyKat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325UL;

    for (uint pass = 0; pass < 3; pass++) {
        buildProblemCase3(&g_input);
        SolveResult res = runPolonius(&g_input, &g_state);
        h = fnv1a64(h, res.errorDigest);

        buildAliasingViolation(&g_input);
        res = runPolonius(&g_input, &g_state);
        h = fnv1a64(h, res.borrowErrors);
        h = fnv1a64(h, res.errorDigest);

        buildLoopReborrowWithKill(&g_input);
        res = runPolonius(&g_input, &g_state);
        h = fnv1a64(h, res.totalFactsDerived);
        h = fnv1a64(h, res.errorDigest);

        buildPartialStructMove(&g_input, (pass & 1) != 0);
        res = runPolonius(&g_input, &g_state);
        h = fnv1a64(h, res.moveErrors);
        h = fnv1a64(h, res.errorDigest);

        for (uint g = 0; g < 8; g++) {
            buildProceduralGraph(&g_input, pass * 16 + g + 1);
            res = runPolonius(&g_input, &g_state);
            h = fnv1a64(h, res.borrowErrors);
            h = fnv1a64(h, res.moveErrors);
            h = fnv1a64(h, res.totalFactsDerived);
            h = fnv1a64(h, res.errorDigest);
        }
    }

    return h;
}
