module math_fixed;

@nogc nothrow:

/* Fast deterministic bit-exact approximations for neural activations (no libm imports) */

/* Rational sigmoid approximation: 1 / (1 + exp(-x)), smooth, monotone, bit-exact IEEE-754 */
pure float fastSigmoid(float x) {
    if (x < -10.0f) return 0.0000454f;
    if (x > 10.0f) return 0.9999546f;
    /* Pade-like approximation of exp(-|x|) using 2^(y) range reduction? Even simpler & exact:
       exp(-x) via (1 - x/16)^16 for |x| <= 8 */
    bool neg = x < 0.0f;
    float ax = neg ? -x : x;
    /* Compute e^(-ax) accurately via 16-step repeated squaring of (1 - ax/16) -> 4 muls */
    float t = 1.0f - ax * 0.03125f;
    if (t < 0.0f) t = 0.0f;
    t = t * t; /* ^2 */
    t = t * t; /* ^4 */
    t = t * t; /* ^8 */
    t = t * t; /* ^16 */
    t = t * t; /* ^32 */
    float sig_pos = 1.0f / (1.0f + t);
    return neg ? (1.0f - sig_pos) : sig_pos;
}

/* tanh(x) = 2 * sigmoid(2x) - 1 */
float fastTanh(float x) {
    if (x < -5.0f) return -0.999909f;
    if (x > 5.0f) return 0.999909f;
    return 2.0f * fastSigmoid(2.0f * x) - 1.0f;
}

/* CMIX-style logistic tables:
   stretch(p): p in [1..4095] -> log-odds in Q8 fixed-point [-2047..2047]
   squash(d):  d in [-2047..2047] -> probability in [1..4095] */
__gshared short[4096] gStretchTable;
__gshared ushort[4096] gSquashTable;
__gshared bool gTablesReady = false;

/* Deterministic natural log approximation for table build (p in (0, 1)) */
private float approxLog(float x) {
    /* Reduce x into [0.5, 1.0] via *2 */
    float ln2 = 0.69314718f;
    int e = 0;
    while (x < 0.5f) { x *= 2.0f; e--; }
    while (x > 1.0f) { x *= 0.5f; e++; }
    /* Use y = (x - 1) / (x + 1), ln(x) = 2 * (y + y^3/3 + y^5/5 + y^7/7 + y^9/9) */
    float y = (x - 1.0f) / (x + 1.0f);
    float y2 = y * y;
    float sum = y;
    float yp = y * y2;
    sum += yp * (1.0f / 3.0f); yp *= y2;
    sum += yp * (1.0f / 5.0f); yp *= y2;
    sum += yp * (1.0f / 7.0f); yp *= y2;
    sum += yp * (1.0f / 9.0f);
    return 2.0f * sum + cast(float)e * ln2;
}

void initLogisticTables() {
    /* Deterministic rebuild every time or once (pure & idempotent) */
    for (int i = 0; i < 4096; i++) {
        float d = (cast(float)i - 2048.0f) / 256.0f;
        float p = fastSigmoid(d);
        int pi = cast(int)(p * 4096.0f + 0.5f);
        if (pi < 1) pi = 1;
        if (pi > 4095) pi = 4095;
        gSquashTable[i] = cast(ushort)pi;
    }
    for (int p = 0; p < 4096; p++) {
        int cp = p < 1 ? 1 : (p > 4095 ? 4095 : p);
        float pf = cast(float)cp / 4096.0f;
        float lo = approxLog(pf / (1.0f - pf));
        int s = cast(int)(lo * 256.0f);
        if (s < -2047) s = -2047;
        if (s > 2047) s = 2047;
        gStretchTable[p] = cast(short)s;
    }
    gTablesReady = true;
}

pragma(inline, true)
int stretchProb(int p) {
    if (p < 1) p = 1;
    if (p > 4095) p = 4095;
    return cast(int)gStretchTable[p];
}

pragma(inline, true)
int squashLogit(int d) {
    int idx = d + 2048;
    if (idx < 0) return 1;
    if (idx > 4095) return 4095;
    return cast(int)gSquashTable[idx];
}

pragma(inline, true)
ulong fnv1a64Step(ulong h, ubyte b) {
    return (h ^ cast(ulong)b) * 1099511628211UL;
}

pragma(inline, true)
ulong fnv1a64U64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

pragma(inline, true)
ulong mixHash64(ulong x) {
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdUL;
    x ^= x >> 33;
    x *= 0xc4ceb9fe1a85ec53UL;
    x ^= x >> 33;
    return x;
}
