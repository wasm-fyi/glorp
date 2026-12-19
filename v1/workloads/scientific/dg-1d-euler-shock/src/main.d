module main;

import math_det;
import problems;
import rkdg;

@nogc nothrow:

// Static workspace (uninitialized BSS; explicitly cleared by clearWorkspace before each problem)
// avoids stack overflow and guarantees zero heap leaks / full idempotency.
__gshared DGWorkspace gWorkspace = void;

extern(C) ulong benchmark() {
    SolverMetrics mSod = runSodBenchmark(gWorkspace);
    SolverMetrics mShu = runShuOsherBenchmark(gWorkspace);
    SolverMetrics mLax = runLaxBenchmark(gWorkspace);

    ulong h = fnv1aInit();
    h = fnv1aMixU64(h, mSod.fieldHash);
    h = fnv1aMixU64(h, mShu.fieldHash);
    h = fnv1aMixU64(h, mLax.fieldHash);

    // Sanity check invariants encoded into checksum (conservation & positive step counts)
    ulong sanity = 0;
    if (mSod.steps > 10 && mSod.totalMass > 0.55 && mSod.totalMass < 0.57) sanity |= 1UL;
    if (mShu.steps > 50 && mShu.maxMach > 1.5 && mShu.densityTV > 2.0) sanity |= 2UL;
    if (mLax.steps > 10 && mLax.totalMass > 0.45 && mLax.totalMass < 0.55) sanity |= 4UL;
    h = fnv1aMixU64(h, sanity);

    return h;
}
