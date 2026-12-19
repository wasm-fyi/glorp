module bond_universe;

import types;

@nogc nothrow:

struct YieldCurveParams {
    double beta0;
    double beta1;
    double beta2;
    double tau;
    double parallelShiftBps;
    double steepenerBps;
    double reinvRate;
}

// Nelson-Siegel spot rate at maturity t (years)
double spotRate(const ref YieldCurveParams yc, int t) {
    double tf = cast(double)t;
    double x = tf / yc.tau;
    double ex = dExp(-x);
    double f1 = (1.0 - ex) / x;
    double f2 = f1 - ex;
    double base = yc.beta0 + yc.beta1 * f1 + yc.beta2 * f2;
    double shift = yc.parallelShiftBps * 1.0e-4;
    double steep = (yc.steepenerBps * 1.0e-4) * ((tf - 10.0) / 30.0);
    double r = base + shift + steep;
    if (r < 0.005) r = 0.005;
    return r;
}

void buildLiabilities(int scenarioIdx, double[HORIZON_YEARS]* outLiab) {
    // Realistic defined-benefit pension cashflow profile ($k per year):
    // Hump around years 8..18 (baby-boomer retirement wave), COLA indexing, mortality decay.
    double cola = scenarioIdx == 1 ? 0.026 : (scenarioIdx == 2 ? 0.021 : 0.023);
    for (int t = 0; t < HORIZON_YEARS; ++t) {
        double yr = cast(double)(t + 1);
        double activeWave = 1800.0 + 1450.0 * dExp(-0.0085 * (yr - 13.0) * (yr - 13.0));
        double tailDecay  = dExp(-0.024 * (yr > 16.0 ? yr - 16.0 : 0.0));
        double inflation  = dPow1p(cola, t);
        (*outLiab)[t] = activeWave * tailDecay * inflation;
    }
}

void buildBondUniverse(const ref YieldCurveParams yc, BondSpec[NUM_BONDS]* bonds) {
    // Deterministic 64-bond dedication universe covering maturities 1..40:
    // - 0..29: Treasury Note/Bonds & STRIPS spanning years 1..40
    // - 30..45: Agency Bullets spanning years 2..38
    // - 46..63: Investment-Grade Corporates spanning years 3..35
    static immutable int[NUM_BONDS] maturities = [
         1,  2,  3,  4,  5,  6,  7,  8,  9, 10,
        11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
        22, 24, 25, 27, 29, 30, 32, 35, 38, 40,
         2,  4,  6,  8, 10, 12, 14, 16, 18, 20,
        23, 26, 28, 31, 34, 39,
         3,  5,  7,  9, 11, 13, 15, 17, 19, 21,
        23, 25, 28, 30, 33, 35, 37, 40
    ];

    for (int j = 0; j < NUM_BONDS; ++j) {
        BondSpec b;
        b.id = j;
        b.maturityYear = maturities[j];

        if (j < 30) {
            if ((j % 3) == 0 && b.maturityYear >= 6) {
                b.assetClass = BondClass.TreasuryStrip;
                b.couponRate = 0.0;
                b.oasBps = 2.0;
                b.maxUnits = 950.0;
            } else {
                b.assetClass = BondClass.TreasuryNoteBond;
                b.couponRate = 0.032 + 0.0005 * cast(double)(j % 11);
                b.oasBps = 4.0;
                b.maxUnits = 1100.0;
            }
        } else if (j < 46) {
            b.assetClass = BondClass.AgencyBullet;
            b.couponRate = 0.038 + 0.0007 * cast(double)((j - 30) % 9);
            b.oasBps = 26.0 + 1.5 * cast(double)((j - 30) % 5);
            b.maxUnits = 700.0;
        } else {
            b.assetClass = BondClass.IgCorporate;
            b.couponRate = 0.046 + 0.0011 * cast(double)((j - 46) % 10);
            b.oasBps = 82.0 + 4.5 * cast(double)((j - 46) % 7);
            b.maxUnits = 450.0;
        }

        // Long-end anchor bonds need generous capacity so 40-year feasibility always holds
        if (b.maturityYear >= 38) {
            b.maxUnits = 2500.0;
        }

        // Price bond by discounting annual cashflows at spotRate(t) + oasBps
        double dirty = 0.0;
        double durNum = 0.0;
        double convNum = 0.0;
        double couponDollar = FACE_VALUE * b.couponRate;
        double oas = b.oasBps * 1.0e-4;

        for (int t = 1; t <= b.maturityYear; ++t) {
            double cf = couponDollar + (t == b.maturityYear ? FACE_VALUE : 0.0);
            double r = spotRate(yc, t) + oas;
            double df = 1.0 / dPow1p(r, t);
            double pv = cf * df;
            dirty += pv;
            durNum += cast(double)t * pv;
            convNum += cast(double)t * cast(double)(t + 1) * pv / ((1.0 + r) * (1.0 + r));
        }

        // Bid-ask execution friction (Treasury 3 bps, Agency 8 bps, IG Corp 18 bps)
        double askSlip = b.assetClass == BondClass.IgCorporate ? 1.0018
                       : (b.assetClass == BondClass.AgencyBullet ? 1.0008 : 1.0003);
        b.dirtyPrice = dirty * askSlip;
        b.macaulayDur = durNum / dirty;
        b.convexity = convNum / dirty;
        b.ytm = spotRate(yc, b.maturityYear) + oas;

        (*bonds)[j] = b;
    }
}
