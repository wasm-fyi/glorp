module main;

import core.simd;
import hawkes;

extern(C) @nogc nothrow:

private __gshared OrderEvent[MAX_EVENTS] gEvents;
private __gshared HawkesModel2x2 gM2;
private __gshared HawkesModel4 gM4;
private __gshared HawkesTrackerState gState;

private ulong fnv64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

// Saturating float->int conversion exercises Wasm 2.0 nontrapping-fptoint
private long quantSat(double x, double scale) {
    double v = x * scale;
    if (v > 9.0e18) v = 9.0e18;
    if (v < -9.0e18) v = -9.0e18;
    return cast(long)v;
}

private void setupSessionModel(int session) {
    // 4 market microstructure regimes:
    // 0: Normal US Equity Lit Book
    // 1: Earnings Volatility Surge (high self-excitation)
    // 2: Quote-Stuffing / HFT Cancel Wave (strong trade->cancel cross-excitation)
    // 3: Macro News Sweep (balanced buy/sell bursts)
    double scale = 1.0 + 0.12 * cast(double)session;
    initModel2x2(&gM2,
        12.0 * scale, 28.0 * scale,
        16.0, 4.5, 11.0, 22.0,
        45.0, 38.0, 40.0, 52.0);

    float s = cast(float)scale;
    gM4.mu = make4(6.0f * s, 6.0f * s, 14.0f * s, 14.0f * s);
    // Row 0 (BuyTrade): strongly self-exciting, weak cancel feedback
    gM4.alpha[0] = [14.0f, 3.0f, 2.0f, 4.0f];
    gM4.beta[0]  = [42.0f, 36.0f, 48.0f, 48.0f];
    // Row 1 (SellTrade)
    gM4.alpha[1] = [3.0f, 14.5f, 4.0f, 2.0f];
    gM4.beta[1]  = [36.0f, 42.0f, 48.0f, 48.0f];
    // Row 2 (BidCancel): triggered by trades & self-cancels
    gM4.alpha[2] = [9.5f, 7.0f, 18.0f, 3.5f];
    gM4.beta[2]  = [40.0f, 40.0f, 52.0f, 46.0f];
    // Row 3 (AskCancel)
    gM4.alpha[3] = [7.0f, 9.5f, 3.5f, 18.0f];
    gM4.beta[3]  = [40.0f, 40.0f, 46.0f, 52.0f];
}

private bool verifyKat() {
    setupSessionModel(0);

    // 1. Subcritical branching condition: spectral radius < 1.0
    double rho = spectralRadius2x2(&gM2);
    if (rho <= 0.1 || rho >= 0.99) return false;

    // 2. Stationary intensity formula: (I - Gamma) * E[lambda] == mu
    double2 stat = stationaryIntensity2x2(&gM2);
    double lhs0 = (1.0 - gM2.gamma[0][0]) * stat[0] - gM2.gamma[0][1] * stat[1];
    double lhs1 = -gM2.gamma[1][0] * stat[0] + (1.0 - gM2.gamma[1][1]) * stat[1];
    if (llvmFabs(lhs0 - gM2.mu[0]) > 1e-9) return false;
    if (llvmFabs(lhs1 - gM2.mu[1]) > 1e-9) return false;

    // 3. Exact O(1) recursion vs naive O(N^2) Hawkes sum equivalence on 48 events
    simulateOrderFlow(&gM4, gEvents.ptr, 48, 0xCAFE123456789ABUL);
    initTracker(&gState);

    double maxErr = 0.0;
    for (int k = 0; k < 48; k++) {
        double tk = gEvents[k].time;
        int k2 = (gEvents[k].kind < 2) ? 0 : 1;

        // Naive O(k) sum for intensity at t_k^-
        double naive0 = gM2.mu[0];
        double naive1 = gM2.mu[1];
        for (int p = 0; p < k; p++) {
            double dt = tk - gEvents[p].time;
            int kp = (gEvents[p].kind < 2) ? 0 : 1;
            naive0 += gM2.alpha[0][kp] * llvmExp(-gM2.beta[0][kp] * dt);
            naive1 += gM2.alpha[1][kp] * llvmExp(-gM2.beta[1][kp] * dt);
        }

        stepHawkesEvent(&gState, &gM2, &gM4, tk, gEvents[k].kind, gEvents[k].volume);

        // Reconstruct intensity at t_k^- right before jump (subtract post-jump alpha)
        double2 post0 = gM2.alpha[0] * gState.r2[0];
        double2 post1 = gM2.alpha[1] * gState.r2[1];
        double rec0 = gM2.mu[0] + post0[0] + post0[1] - gM2.alpha[0][k2];
        double rec1 = gM2.mu[1] + post1[0] + post1[1] - gM2.alpha[1][k2];

        double e0 = llvmFabs(rec0 - naive0);
        double e1 = llvmFabs(rec1 - naive1);
        if (e0 > maxErr) maxErr = e0;
        if (e1 > maxErr) maxErr = e1;
    }
    if (maxErr > 1e-10) return false;

    // 4. Time-rescaling sanity: compensator total should track total event count
    double totalComp = gState.comp2[0] + gState.comp2[1];
    if (totalComp < 15.0 || totalComp > 120.0) return false;

    return true;
}

ulong benchmark() {
    if (!verifyKat()) return 0xDEAD0001UL;

    static immutable ulong[4] seeds = [
        0x243F6A8885A308D3UL,
        0x13198A2E03707344UL,
        0xA4093822299F31D0UL,
        0x082EFA98EC4E6C89UL
    ];

    ulong h = 14695981039346656037UL;

    for (int session = 0; session < 4; session++) {
        setupSessionModel(session);
        int n = simulateOrderFlow(&gM4, gEvents.ptr, MAX_EVENTS, seeds[session]);
        initTracker(&gState);

        for (int i = 0; i < n; i++) {
            stepHawkesEvent(&gState, &gM2, &gM4, gEvents[i].time, gEvents[i].kind, gEvents[i].volume);
            if ((i & 255) == 255) {
                h = fnv64(h, cast(ulong)quantSat(gState.comp2[0], 1e4));
                h = fnv64(h, cast(ulong)quantSat(gState.comp2[1], 1e4));
                h = fnv64(h, cast(ulong)quantSat(gState.toxicitySum, 1e4));
            }
        }

        h = fnv64(h, cast(ulong)quantSat(gState.ll2[0] + gState.ll2[1], 1e4));
        for (int c = 0; c < 4; c++) {
            h = fnv64(h, cast(ulong)gState.counts[c]);
            h = fnv64(h, cast(ulong)quantSat(gState.comp4[c], 1e4));
            h = fnv64(h, cast(ulong)quantSat(gState.ll4[c], 1e4));
        }
        h = fnv64(h, cast(ulong)quantSat(gState.cancelRatioSum / cast(double)n, 1e6));
    }

    return h;
}
