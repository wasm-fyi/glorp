module types;

@nogc nothrow:

enum int HORIZON_YEARS = 40;
enum int NUM_BONDS     = 64;
enum int NUM_REINV     = HORIZON_YEARS - 1; // 39 carry-forward cash variables
enum int NUM_SLACK     = HORIZON_YEARS;     // 40 surplus cash variables
enum int NUM_ARTIF     = HORIZON_YEARS;     // 40 Phase-I artificial variables
enum int TOTAL_VARS    = NUM_BONDS + NUM_REINV + NUM_SLACK + NUM_ARTIF; // 183

enum double FACE_VALUE = 100.0;
enum double INF_BOUND  = 1.0e18;

enum ubyte VAR_BASIC = 0;
enum ubyte VAR_LOWER = 1;
enum ubyte VAR_UPPER = 2;

enum BondClass : ubyte {
    TreasuryStrip = 0,
    TreasuryNoteBond = 1,
    AgencyBullet = 2,
    IgCorporate = 3,
}

struct BondSpec {
    int id;
    int maturityYear;      // 1 .. 40
    BondClass assetClass;
    double couponRate;     // annual coupon rate (e.g. 0.0425)
    double oasBps;         // option-adjusted spread in bps
    double dirtyPrice;     // per 100 face
    double ytm;            // yield to maturity
    double macaulayDur;    // Macaulay duration in years
    double convexity;      // convexity
    double maxUnits;       // concentration cap in 100-face units
}

struct AlmScenarioResult {
    int status;            // 0 = optimal, <0 = infeasible/error
    int phase1Pivots;
    int phase2Pivots;
    double totalCost;      // minimum portfolio cost ($ thousands)
    double totalLiabilityPv;
    double portfolioDur;
    double portfolioConv;
    double terminalSurplus;
    double maxAnnualSurplus;
    double[NUM_BONDS] units;
}

extern(C) {
    ulong XXH64(const(void)* input, size_t length, ulong seed);
    double fabs(double x) @nogc nothrow;
    double sqrt(double x) @nogc nothrow;
    double exp(double x) @nogc nothrow;
    double pow(double x, double y) @nogc nothrow;
}

// Pure D math helpers (no libm dependency needed in wasm64 -betterC)
double dAbs(double x) {
    return x < 0.0 ? -x : x;
}

double dExp(double x) {
    if (x < -40.0) return 0.0;
    if (x > 40.0) x = 40.0;
    // Range reduction: exp(x) = 2^k * exp(r), |r| <= ln(2)/2
    enum double INV_LN2 = 1.44269504088896340736;
    enum double LN2_HI  = 0.69314718036912381649;
    enum double LN2_LO  = 1.90821492927058770002e-10;
    double kf = x * INV_LN2;
    long k = cast(long)(kf >= 0.0 ? kf + 0.5 : kf - 0.5);
    double r = (x - cast(double)k * LN2_HI) - cast(double)k * LN2_LO;
    // 11-term Horner Taylor for exp(r)
    double t = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
               r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 +
               r * (1.0 / 40320.0 + r * (1.0 / 362880.0 + r / 3628800.0)))))))));
    // Multiply by 2^k
    if (k > 0) {
        for (long i = 0; i < k; ++i) t *= 2.0;
    } else if (k < 0) {
        for (long i = 0; i < -k; ++i) t *= 0.5;
    }
    return t;
}

double dPow1p(double r, int n) {
    double acc = 1.0;
    double base = 1.0 + r;
    int e = n;
    while (e > 0) {
        if ((e & 1) != 0) acc *= base;
        base *= base;
        e >>= 1;
    }
    return acc;
}
