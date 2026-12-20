module main;

import rk4;

@nogc nothrow:

private ulong fnvMix(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    h ^= h >> 29;
    return h;
}

private ulong quantizeF64(double x) {
    // Saturating float-to-int + stable scale so cross-engine rounding stays exact
    double scaled = x * 1e6;
    if (scaled > 4e15) scaled = 4e15;
    if (scaled < -4e15) scaled = -4e15;
    long q = cast(long)scaled;
    return cast(ulong)q;
}

extern(C) ulong benchmark() {
    Params[4] regimes;
    regimes[0] = Params(10.0, 28.0, 8.0 / 3.0, 2.5, 0.35, 0.45);
    regimes[1] = Params(10.0, 28.0, 8.0 / 3.0, 2.5, 0.35, 0.45);
    regimes[2] = Params(10.0, 28.0, 8.0 / 3.0, 4.5, 0.50, 0.75);
    regimes[3] = Params(12.0, 32.0, 8.0 / 3.0, 1.5, 0.25, 0.30);

    State6[4] inits;
    inits[0] = State6([1.0, 1.0, 1.0, 0.5, 0.0, 0.0]);
    // Slightly perturbed initial condition to probe chaotic divergence
    inits[1] = State6([1.0 + 1e-6, 1.0, 1.0, 0.5, 0.0, 0.0]);
    inits[2] = State6([-4.5, 3.2, 22.0, -1.2, 0.8, 0.0]);
    inits[3] = State6([2.5, -1.8, 15.0, 1.7, -0.4, 0.0]);

    ulong h = 0xcbf29ce484222325UL;
    State6[2] twinEnd;

    for (uint r = 0; r < 4; r++) {
        TrajectorySummary sum = integrateCoupledSystem(inits[r], regimes[r], 0.0025, 3200, 4);
        if (r < 2) {
            twinEnd[r] = sum.finalState;
        }
        h = fnvMix(h, r);
        h = fnvMix(h, sum.poincareCount);
        h = fnvMix(h, sum.storedSamples);
        h = fnvMix(h, quantizeF64(sum.maxNorm));
        h = fnvMix(h, quantizeF64(sum.minU));
        h = fnvMix(h, quantizeF64(sum.maxU));
        for (int i = 0; i < 6; i++) {
            h = fnvMix(h, quantizeF64(sum.finalState.v[i]));
        }
        for (uint s = 0; s < sum.storedSamples; s += 16) {
            for (int j = 0; j < 6; j++) {
                h = fnvMix(h, quantizeF64(gTraj[s].v[j]));
            }
        }
    }

    // Fold finite-time separation between perturbed Lorenz-VdP trajectories
    double sepSq = 0.0;
    for (int i = 0; i < 5; i++) {
        double d = twinEnd[0].v[i] - twinEnd[1].v[i];
        sepSq += d * d;
    }
    h = fnvMix(h, quantizeF64(sepSq));
    return h;
}
