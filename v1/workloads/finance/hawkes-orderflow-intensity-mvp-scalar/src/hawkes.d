module hawkes;

import core.simd;

extern(C) @nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double llvmSqrt(double x);

pragma(LDC_intrinsic, "llvm.fabs.f64")
double llvmFabs(double x);

pragma(LDC_intrinsic, "llvm.log.f64")
double llvmLog(double x);

pragma(LDC_intrinsic, "llvm.exp.f64")
double llvmExp(double x);

enum int MAX_EVENTS = 4096;
enum int NUM_CH = 4; // 0: BuyTrade, 1: SellTrade, 2: BidCancel, 3: AskCancel

struct OrderEvent {
    double time;
    int kind;     // 0..3
    float volume; // lot size
}

// 2x2 core Trade vs Cancel Hawkes parameters + 4x4 full LOB channel extension
// Stored in SIMD128-aligned double2 rows for vectorized excitation decay & dot products
align(16) struct HawkesModel2x2 {
    double2 mu;          // [lambda0_trade, lambda0_cancel]
    double2[2] alpha;    // alpha[i][j]: excitation of event j on channel i
    double2[2] beta;     // beta[i][j]: decay rate
    double2[2] gamma;    // alpha / beta branching ratios
}

align(16) struct HawkesModel4 {
    float4 mu;           // 4-channel baseline intensities
    float4[4] alpha;     // 4x4 excitation amplitudes (row i, col j)
    float4[4] beta;      // 4x4 exponential decay rates
}

align(16) struct HawkesTrackerState {
    double lastTime;
    double2[2] r2;       // 2x2 recursive excitation accumulators R_ij(t)
    double2 comp2;       // cumulative compensator Lambda_i(T) for [Trade, Cancel]
    double2 ll2;         // exact point-process log-likelihood for [Trade, Cancel]
    float4[4] r4;        // 4x4 recursive excitation accumulators
    double[4] comp4;
    double[4] ll4;
    double toxicitySum;
    double cancelRatioSum;
    int[4] counts;
}

pragma(inline, true)
double2 splat2(double v) {
    double2 r = v;
    return r;
}

pragma(inline, true)
double2 make2(double a, double b) {
    double2 r = void;
    r[0] = a;
    r[1] = b;
    return r;
}

pragma(inline, true)
float4 splat4(float v) {
    float4 r = v;
    return r;
}

pragma(inline, true)
float4 make4(float a, float b, float c, float d) {
    float4 r = void;
    r[0] = a;
    r[1] = b;
    r[2] = c;
    r[3] = d;
    return r;
}

// Fast SIMD128 4-lane exp(-x) for x >= 0 via polynomial approximation on reduced range
pragma(inline, true)
float4 expNeg4(float4 x) {
    // Clamp x in [0, 40]
    float4 zero = splat4(0.0f);
    float4 maxX = splat4(40.0f);
    foreach (k; 0 .. 4) {
        if (x[k] < 0.0f) x[k] = 0.0f;
        if (x[k] > 40.0f) x[k] = 40.0f;
    }
    // exp(-x) = (exp(-x / 16))^16 using degree-4 Taylor on [0, 2.5]
    float4 u = x * splat4(-0.0625f);
    float4 p = splat4(1.0f) + u * (splat4(1.0f) + u * (splat4(0.5f)
        + u * (splat4(1.0f / 6.0f) + u * splat4(1.0f / 24.0f))));
    // Square 4 times: p^16
    p = p * p;
    p = p * p;
    p = p * p;
    p = p * p;
    return p;
}

// Spectral radius of 2x2 non-negative branching matrix Gamma = alpha ./ beta
double spectralRadius2x2(const HawkesModel2x2* m) {
    double g00 = m.alpha[0][0] / m.beta[0][0];
    double g01 = m.alpha[0][1] / m.beta[0][1];
    double g10 = m.alpha[1][0] / m.beta[1][0];
    double g11 = m.alpha[1][1] / m.beta[1][1];
    double tr = g00 + g11;
    double det = g00 * g11 - g01 * g10;
    double disc = tr * tr - 4.0 * det;
    if (disc < 0.0) disc = 0.0;
    return 0.5 * (tr + llvmSqrt(disc));
}

// Stationary mean intensity E[lambda] = (I - Gamma)^{-1} * mu for 2x2 model
double2 stationaryIntensity2x2(const HawkesModel2x2* m) {
    double a00 = 1.0 - m.alpha[0][0] / m.beta[0][0];
    double a01 = -(m.alpha[0][1] / m.beta[0][1]);
    double a10 = -(m.alpha[1][0] / m.beta[1][0]);
    double a11 = 1.0 - m.alpha[1][1] / m.beta[1][1];
    double det = a00 * a11 - a01 * a10;
    double invDet = 1.0 / det;
    double l0 = (a11 * m.mu[0] - a01 * m.mu[1]) * invDet;
    double l1 = (-a10 * m.mu[0] + a00 * m.mu[1]) * invDet;
    return make2(l0, l1);
}

void initModel2x2(HawkesModel2x2* m,
                  double mu0, double mu1,
                  double a00, double a01, double a10, double a11,
                  double b00, double b01, double b10, double b11) {
    m.mu = make2(mu0, mu1);
    m.alpha[0] = make2(a00, a01);
    m.alpha[1] = make2(a10, a11);
    m.beta[0]  = make2(b00, b01);
    m.beta[1]  = make2(b10, b11);
    m.gamma[0] = m.alpha[0] / m.beta[0];
    m.gamma[1] = m.alpha[1] / m.beta[1];
}

void initTracker(HawkesTrackerState* st) {
    st.lastTime = 0.0;
    st.r2[0] = splat2(0.0);
    st.r2[1] = splat2(0.0);
    st.comp2 = splat2(0.0);
    st.ll2   = splat2(0.0);
    for (int i = 0; i < 4; i++) {
        st.r4[i] = splat4(0.0f);
        st.comp4[i] = 0.0;
        st.ll4[i] = 0.0;
        st.counts[i] = 0;
    }
    st.toxicitySum = 0.0;
    st.cancelRatioSum = 0.0;
}

// O(1) exact recursive update for 2x2 Trade/Cancel Hawkes + 4x4 SIMD LOB Hawkes
void stepHawkesEvent(HawkesTrackerState* st, const HawkesModel2x2* m2, const HawkesModel4* m4,
                     double t, int kind4, float vol) {
    double dt = t - st.lastTime;
    if (dt < 0.0) dt = 0.0;

    // 1. Update 2x2 exact recursive kernels R_ij(t) = exp(-beta_ij * dt) * R_ij(t_prev)
    //    and integrate compensator Lambda_i over [t_prev, t]
    int kind2 = (kind4 < 2) ? 0 : 1; // 0 = Trade, 1 = Cancel

    double2 e0 = make2(llvmExp(-m2.beta[0][0] * dt), llvmExp(-m2.beta[0][1] * dt));
    double2 e1 = make2(llvmExp(-m2.beta[1][0] * dt), llvmExp(-m2.beta[1][1] * dt));
    double2 one2 = splat2(1.0);

    double2 inc0 = m2.gamma[0] * st.r2[0] * (one2 - e0);
    double2 inc1 = m2.gamma[1] * st.r2[1] * (one2 - e1);
    st.comp2[0] += m2.mu[0] * dt + inc0[0] + inc0[1];
    st.comp2[1] += m2.mu[1] * dt + inc1[0] + inc1[1];

    st.r2[0] = st.r2[0] * e0;
    st.r2[1] = st.r2[1] * e1;

    // Left-continuous pre-jump intensity lambda_i(t^-)
    double2 p0 = m2.alpha[0] * st.r2[0];
    double2 p1 = m2.alpha[1] * st.r2[1];
    double lam2_0 = m2.mu[0] + p0[0] + p0[1];
    double lam2_1 = m2.mu[1] + p1[0] + p1[1];

    if (kind2 == 0) {
        st.ll2[0] += llvmLog(lam2_0);
    } else {
        st.ll2[1] += llvmLog(lam2_1);
    }

    // Jump increment at t^+
    st.r2[0][kind2] += 1.0;
    st.r2[1][kind2] += 1.0;

    // 2. 4x4 SIMD128 full LOB excitation update (BuyTrade, SellTrade, BidCancel, AskCancel)
    float dtF = cast(float)dt;
    float4 vDt = splat4(dtF);
    float4[4] lam4Vec;
    float[4] lam4;
    float weight = 0.75f + 0.25f * vol;

    for (int r = 0; r < 4; r++) {
        float4 dec = expNeg4(m4.beta[r] * vDt);
        float4 one4 = splat4(1.0f);
        float4 gam = m4.alpha[r] / m4.beta[r];
        float4 compVec = gam * st.r4[r] * (one4 - dec);
        double dComp = cast(double)m4.mu[r] * dt
            + cast(double)(compVec[0] + compVec[1] + compVec[2] + compVec[3]);
        st.comp4[r] += dComp;

        st.r4[r] = st.r4[r] * dec;
        float4 contrib = m4.alpha[r] * st.r4[r];
        lam4[r] = m4.mu[r] + contrib[0] + contrib[1] + contrib[2] + contrib[3];
    }

    st.ll4[kind4] += llvmLog(cast(double)lam4[kind4]);
    for (int r = 0; r < 4; r++) {
        st.r4[r][kind4] += weight;
    }

    // Order-flow imbalance & cancel-to-trade pressure metrics
    double imb = cast(double)(lam4[0] - lam4[1]) / cast(double)(lam4[0] + lam4[1] + 1e-6f);
    double cRatio = lam2_1 / (lam2_0 + 1e-6);
    st.toxicitySum += llvmFabs(imb);
    st.cancelRatioSum += cRatio;
    st.counts[kind4]++;
    st.lastTime = t;
}

// Ogata's thinning algorithm for generating realistic 4-channel clustered order-flow streams
int simulateOrderFlow(const HawkesModel4* m4, OrderEvent* outEvents, int nEvents, ulong seed) {
    ulong rng = seed;
    float4[4] r4;
    for (int i = 0; i < 4; i++) r4[i] = splat4(0.0f);

    double t = 0.0;
    int idx = 0;

    while (idx < nEvents) {
        // Compute current upper bound M = sum_i lambda_i(t^+)
        float[4] lam;
        float mBound = 0.0f;
        for (int i = 0; i < 4; i++) {
            float4 c = m4.alpha[i] * r4[i];
            lam[i] = m4.mu[i] + c[0] + c[1] + c[2] + c[3];
            mBound += lam[i];
        }
        if (mBound < 1.0f) mBound = 1.0f;

        // Exponential candidate interarrival
        rng += 0x9e3779b97f4a7c15UL;
        ulong z = rng;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        z ^= (z >> 31);
        double u1 = cast(double)(z >> 11) * (1.0 / 9007199254740992.0);
        if (u1 < 1e-12) u1 = 1e-12;
        double dt = -llvmLog(u1) / cast(double)mBound;
        t += dt;

        // Decay state to candidate time t
        float4 vDt = splat4(cast(float)dt);
        float[4] lamNew;
        float totalLam = 0.0f;
        for (int i = 0; i < 4; i++) {
            float4 dec = expNeg4(m4.beta[i] * vDt);
            r4[i] = r4[i] * dec;
            float4 c = m4.alpha[i] * r4[i];
            lamNew[i] = m4.mu[i] + c[0] + c[1] + c[2] + c[3];
            totalLam += lamNew[i];
        }

        // Acceptance test
        rng += 0x9e3779b97f4a7c15UL;
        z = rng;
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
        z ^= (z >> 31);
        double u2 = cast(double)(z >> 11) * (1.0 / 9007199254740992.0);
        float target = cast(float)u2 * mBound;

        if (target <= totalLam) {
            int kind = 0;
            float acc = lamNew[0];
            while (kind < 3 && target > acc) {
                kind++;
                acc += lamNew[kind];
            }
            float vol = 0.5f + cast(float)((z >> 4) & 7UL) * 0.25f;
            float weight = 0.75f + 0.25f * vol;
            for (int i = 0; i < 4; i++) {
                r4[i][kind] += weight;
            }
            outEvents[idx].time = t;
            outEvents[idx].kind = kind;
            outEvents[idx].volume = vol;
            idx++;
        }
    }
    return idx;
}
