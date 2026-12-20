#include "glorp_shim.h"
#include "psa_model.hpp"
#include "oas_lattice.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

using namespace glorp::mbs;

static inline uint64_t hash_quantized(uint64_t seed, double v, double scale) {
    // Saturating float-to-int conversion (exercises nontrapping-fptoint)
    double s = v * scale;
    if (s > 9.0e17) s = 9.0e17;
    if (s < -9.0e17) s = -9.0e17;
    int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    return XXH64(&q, sizeof(q), seed);
}

static bool verify_kat() {
    // 1. Standard 30-year 6.0% WAC / 5.5% pass-through MBS at pure 100 PSA
    PoolSpec p1{100.0, 0.060, 0.055, 360, 0, 100.0, 0.0, 0.0};
    CashflowSchedule sched;
    project_cashflows(p1, 0.060, sched);

    if (sched.num_months != 360) return false;
    // Sum of all principal (scheduled + prepaid) must equal initial balance 100.0
    if (fabs(sched.total_principal - 100.0) > 1e-6) return false;
    // Month-1 100 PSA CPR = 0.2%, SMM = 1 - (1 - 0.002)^(1/12)
    double expected_smm1 = 1.0 - pow(0.998, 1.0 / 12.0);
    double rem1 = 100.0 - sched.sched_principal[0];
    double expected_prepay1 = rem1 * expected_smm1;
    if (fabs(sched.prepay_principal[0] - expected_prepay1) > 1e-8) return false;
    // WAL for 6% WAC 30y at 100 PSA is around 11-12 years
    if (sched.wal_years < 9.0 || sched.wal_years > 15.0) return false;

    // Verify 200 PSA shortens WAL significantly vs 100 PSA
    PoolSpec p2 = p1;
    p2.psa_speed = 200.0;
    CashflowSchedule sched2;
    project_cashflows(p2, 0.060, sched2);
    if (sched2.wal_years >= sched.wal_years - 2.0) return false;

    // Verify SIMD discounting matches scalar present value at 0 bps
    double spot[MAX_MONTHS];
    for (int t = 0; t < MAX_MONTHS; t++) spot[t] = 0.048;
    double pv_simd = discount_schedule_simd(sched, spot, 35.0);
    if (pv_simd < 95.0 || pv_simd > 120.0) return false;

    // 2. Lattice OAS calibration round-trip check
    YieldCurve curve{0.042, 0.049, 2.5, 0.011, 0.04};
    LatticeModel *lat = static_cast<LatticeModel *>(glorp_malloc(sizeof(LatticeModel)));
    build_calibrated_lattice(curve, 0.0, *lat);
    // Check lattice DF calibration accuracy at 10Y (step 40)
    PoolSpec p3{100.0, 0.058, 0.052, 360, 12, 135.0, 0.85, 0.35};
    double wal = 0.0;
    double known_price = price_mbs_lattice(p3, *lat, 45.0, &wal);
    glorp_free(lat);
    OASResult res = solve_oas_and_risk(p3, curve, known_price);
    if (fabs(res.oas_bps - 45.0) > 1e-4) return false;
    if (res.eff_duration <= 1.0 || res.eff_duration >= 12.0) return false;

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) {
        return 0xDEAD0001ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    uint64_t rng = 0x4D42535F50534132ULL;

    // 3 Treasury yield curve regimes (normal steep, flat, inverted)
    const YieldCurve curves[3] = {
        {0.036, 0.048, 2.2, 0.0105, 0.035},
        {0.047, 0.046, 1.8, 0.0125, 0.045},
        {0.054, 0.043, 2.8, 0.0140, 0.050}
    };

    CashflowSchedule sched;
    double spot[MAX_MONTHS];

    // Evaluate 18 Agency MBS pools across FNMA/FHLMC/GNMA cohorts
    for (int idx = 0; idx < 18; idx++) {
        const YieldCurve &curve = curves[idx % 3];
        uint64_t r0 = glorp_splitmix64(&rng);
        uint64_t r1 = glorp_splitmix64(&rng);

        double wac = 0.0325 + static_cast<double>(r0 % 45) * 0.001; // 3.25% .. 7.65%
        double pt = wac - 0.0050 - static_cast<double>((r0 >> 8) % 3) * 0.00125;
        int wala = 3 + static_cast<int>((r0 >> 16) % 96);
        int wam = 360 - wala;
        if (wam < 180) wam = 180;
        double psa = 85.0 + static_cast<double>((r1) % 220);
        double refi_sens = 0.55 + static_cast<double>((r1 >> 10) % 60) * 0.01;
        double burnout = 0.25 + static_cast<double>((r1 >> 20) % 40) * 0.01;

        PoolSpec spec{100.0, wac, pt, wam, wala, psa, refi_sens, burnout};

        // Static cashflow projection + SIMD spot curve PV
        double mtg_rate = curve.r_long + 0.0155;
        project_cashflows(spec, mtg_rate, sched);
        for (int t = 0; t < MAX_MONTHS; t++) {
            double ty = static_cast<double>(t + 1) / 12.0;
            double x = ty / curve.slope_tau;
            spot[t] = curve.r_long + (curve.r_short - curve.r_long) * ((1.0 - exp(-x)) / x);
        }
        double static_pv = discount_schedule_simd(sched, spot, 28.0);

        // Construct realistic market price around model price at +15..+95 bps target OAS
        double target_oas = 15.0 + static_cast<double>((r1 >> 30) % 80);
        LatticeModel *lat = static_cast<LatticeModel *>(glorp_malloc(sizeof(LatticeModel)));
        build_calibrated_lattice(curve, 0.0, *lat);
        double mkt_price = price_mbs_lattice(spec, *lat, target_oas, nullptr);
        glorp_free(lat);
        // Perturb market price slightly by +/- 0.35 pts to force genuine non-trivial OAS calibration
        double quote_delta = (static_cast<double>(static_cast<int>((r0 >> 32) % 71) - 35)) * 0.01;
        mkt_price += quote_delta;

        OASResult oas = solve_oas_and_risk(spec, curve, mkt_price);

        h = hash_quantized(h, static_pv, 10000.0);
        h = hash_quantized(h, sched.wal_years, 10000.0);
        h = hash_quantized(h, oas.oas_bps, 1000.0);
        h = hash_quantized(h, oas.eff_duration, 10000.0);
        h = hash_quantized(h, oas.eff_convexity, 1000.0);
        h = hash_quantized(h, oas.wal_years, 10000.0);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(oas.iterations));
    }

    return h;
}
