module main;

import math_det;
import city;

@nogc nothrow:

// Static workspace in BSS (explicitly reset by each city pipeline run)
// avoids stack overflow, zero heap allocations, and guarantees full idempotency.
__gshared CityWorkspace gWorkspace = void;

extern(C) ulong benchmark() {
    CityMetrics m1 = runMetropolisCity(gWorkspace);
    CityMetrics m2 = runTwinCoreHarborCity(gWorkspace);

    ulong h = fnv1aInit();
    h = fnv1aMixU64(h, m1.combinedHash);
    h = fnv1aMixU64(h, m2.combinedHash);

    ulong sanity = 0;
    if (m1.invariantsOk) sanity |= 1UL;
    if (m2.invariantsOk) sanity |= 2UL;
    h = fnv1aMixU64(h, sanity);

    return h;
}
