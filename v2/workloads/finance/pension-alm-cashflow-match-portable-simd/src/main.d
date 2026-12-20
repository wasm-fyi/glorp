module main;

import types;
import bond_universe;
import simplex_lp;

@nogc nothrow:

extern(C) ulong benchmark() {
    static immutable YieldCurveParams[3] scenarios = [
        // 0: Base upward-sloping curve
        YieldCurveParams(0.0445, -0.0135, -0.0040, 2.4,   0.0,   0.0, 0.0225),
        // 1: +125 bps parallel shock + elevated COLA
        YieldCurveParams(0.0445, -0.0135, -0.0040, 2.4, 125.0,   0.0, 0.0310),
        // 2: Bull steepener (-60 bps front, +75 bps long-end tilt)
        YieldCurveParams(0.0445, -0.0135, -0.0040, 2.4, -20.0,  75.0, 0.0185),
    ];

    ulong digest = 0x50454E53494F4E33UL; // "PENSION3"

    for (int s = 0; s < 3; ++s) {
        double[HORIZON_YEARS] liab;
        BondSpec[NUM_BONDS] bonds;
        AlmScenarioResult res;

        buildLiabilities(s, &liab);
        buildBondUniverse(scenarios[s], &bonds);
        solvePensionAlm(scenarios[s], bonds, liab, &res);

        long[7] summary;
        summary[0] = cast(long)res.status;
        summary[1] = cast(long)(res.phase1Pivots * 1000 + res.phase2Pivots);
        summary[2] = cast(long)(res.totalCost * 100.0 + 0.5);
        summary[3] = cast(long)(res.totalLiabilityPv * 100.0 + 0.5);
        summary[4] = cast(long)(res.portfolioDur * 10000.0 + 0.5);
        summary[5] = cast(long)(res.portfolioConv * 100.0 + 0.5);
        summary[6] = cast(long)(res.terminalSurplus * 100.0 + 0.5);

        digest = XXH64(summary.ptr, summary.sizeof, digest);

        long[NUM_BONDS] qUnits;
        for (int j = 0; j < NUM_BONDS; ++j) {
            qUnits[j] = cast(long)(res.units[j] * 1000.0 + 0.5);
        }
        digest = XXH64(qUnits.ptr, qUnits.sizeof, digest);
    }

    return digest;
}
