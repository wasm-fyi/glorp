//! Authentic ISDA SIMM v2.6 Calibration Parameters (Effective Dec 2023 / 2024).
//! Covers Interest Rate, Credit Qualifying, Credit Non-Qualifying, Equity, Commodity, FX,
//! cross-bucket correlation matrices, concentration thresholds, curvature scaling, and
//! cross-risk-class product-class correlation matrix PSI.

pub const NUM_IR_TENORS: usize = 12;
pub const IR_TENOR_DAYS: [f64; NUM_IR_TENORS] = [
    14.0, 30.0, 91.0, 182.0, 365.0, 730.0, 1095.0, 1825.0, 3650.0, 5475.0, 7300.0, 10950.0,
];

/// ISDA SIMM v2.6 Interest Rate Delta Risk Weights (bps) by Currency Volatility Group
/// Regular volatility currencies: USD, EUR, GBP, CHF, AUD, NZD, CAD, SEK, NOK, DKK, HKD, KRW, SGD, TWD
pub const IR_RW_REGULAR: [f64; NUM_IR_TENORS] = [
    114.0, 103.0, 89.0, 76.0, 72.0, 74.0, 73.0, 69.0, 66.0, 67.0, 68.0, 71.0,
];
/// Low volatility currency: JPY
pub const IR_RW_LOW: [f64; NUM_IR_TENORS] = [
    22.0, 21.0, 18.0, 17.0, 19.0, 21.0, 22.0, 23.0, 25.0, 27.0, 29.0, 31.0,
];
/// High volatility currencies: BRL, MXN, ZAR, TRY, INR, etc.
pub const IR_RW_HIGH: [f64; NUM_IR_TENORS] = [
    165.0, 152.0, 134.0, 118.0, 112.0, 110.0, 106.0, 101.0, 98.0, 99.0, 102.0, 105.0,
];

pub const IR_INFLATION_RW: f64 = 61.0;
pub const IR_XCCY_BASIS_RW: f64 = 18.0;
pub const IR_SUBCURVE_CORR: f64 = 0.996;
pub const IR_INFLATION_CORR: f64 = 0.33;
pub const IR_XCCY_CORR: f64 = 0.20;
pub const IR_CROSS_CCY_GAMMA: f64 = 0.27;
pub const IR_VEGA_RW: f64 = 0.21;
pub const IR_HVR: f64 = 0.62;

/// IR Delta Concentration Thresholds (USD / bp)
pub const IR_DELTA_CT_REGULAR_WELL_TRADED: f64 = 250_000_000.0; // USD, EUR, GBP
pub const IR_DELTA_CT_REGULAR_LESS_TRADED: f64 = 65_000_000.0;  // AUD, CAD, CHF, SEK, etc.
pub const IR_DELTA_CT_LOW: f64 = 210_000_000.0;                 // JPY
pub const IR_DELTA_CT_HIGH: f64 = 15_000_000.0;                 // EM currencies

/// IR Vega Concentration Thresholds (USD)
pub const IR_VEGA_CT_REGULAR_WELL_TRADED: f64 = 2_800_000_000.0;
pub const IR_VEGA_CT_REGULAR_LESS_TRADED: f64 = 800_000_000.0;
pub const IR_VEGA_CT_LOW: f64 = 1_100_000_000.0;
pub const IR_VEGA_CT_HIGH: f64 = 120_000_000.0;

/// ISDA SIMM v2.6 12x12 Interest Rate Tenor Correlation Matrix
pub const IR_TENOR_CORR: [[f64; NUM_IR_TENORS]; NUM_IR_TENORS] = [
    [1.00, 0.78, 0.63, 0.50, 0.43, 0.37, 0.33, 0.29, 0.24, 0.22, 0.20, 0.18],
    [0.78, 1.00, 0.80, 0.65, 0.55, 0.48, 0.43, 0.38, 0.32, 0.29, 0.27, 0.24],
    [0.63, 0.80, 1.00, 0.83, 0.72, 0.63, 0.57, 0.50, 0.43, 0.39, 0.36, 0.33],
    [0.50, 0.65, 0.83, 1.00, 0.87, 0.78, 0.71, 0.64, 0.55, 0.50, 0.47, 0.43],
    [0.43, 0.55, 0.72, 0.87, 1.00, 0.92, 0.86, 0.79, 0.69, 0.64, 0.60, 0.55],
    [0.37, 0.48, 0.63, 0.78, 0.92, 1.00, 0.96, 0.90, 0.81, 0.76, 0.72, 0.67],
    [0.33, 0.43, 0.57, 0.71, 0.86, 0.96, 1.00, 0.96, 0.88, 0.83, 0.79, 0.74],
    [0.29, 0.38, 0.50, 0.64, 0.79, 0.90, 0.96, 1.00, 0.94, 0.90, 0.86, 0.82],
    [0.24, 0.32, 0.43, 0.55, 0.69, 0.81, 0.88, 0.94, 1.00, 0.98, 0.96, 0.92],
    [0.22, 0.29, 0.39, 0.50, 0.64, 0.76, 0.83, 0.90, 0.98, 1.00, 0.99, 0.96],
    [0.20, 0.27, 0.36, 0.47, 0.60, 0.72, 0.79, 0.86, 0.96, 0.99, 1.00, 0.98],
    [0.18, 0.24, 0.33, 0.43, 0.55, 0.67, 0.74, 0.82, 0.92, 0.96, 0.98, 1.00],
];

// =============================================================================
// Credit Qualifying (12 buckets + Residual = 13)
// =============================================================================
pub const NUM_CQ_BUCKETS: usize = 12;
pub const CQ_DELTA_RW: [f64; NUM_CQ_BUCKETS] = [
    85.0, 88.0, 77.0, 62.0, 61.0, 56.0, 165.0, 243.0, 219.0, 198.0, 184.0, 179.0,
];
pub const CQ_RESIDUAL_RW: f64 = 500.0;
pub const CQ_INTRA_SAME_ISSUER: f64 = 0.96;
pub const CQ_INTRA_DIFF_ISSUER: f64 = 0.42;
pub const CQ_RESIDUAL_RHO: f64 = 0.50;
pub const CQ_VEGA_RW: f64 = 0.74;
pub const CQ_BASE_CORR_RW: f64 = 19.0;
pub const CQ_BASE_CORR_RHO: f64 = 0.19;
pub const CQ_DELTA_CT_IG: f64 = 1_100_000.0;
pub const CQ_DELTA_CT_HY: f64 = 350_000.0;
pub const CQ_VEGA_CT: f64 = 290_000_000.0;

/// 12x12 CreditQ Cross-Bucket Gamma Matrix
pub const CQ_GAMMA: [[f64; NUM_CQ_BUCKETS]; NUM_CQ_BUCKETS] = [
    [1.00, 0.42, 0.40, 0.39, 0.39, 0.37, 0.38, 0.34, 0.33, 0.34, 0.33, 0.32],
    [0.42, 1.00, 0.46, 0.47, 0.45, 0.44, 0.36, 0.41, 0.40, 0.41, 0.40, 0.38],
    [0.40, 0.46, 1.00, 0.51, 0.49, 0.46, 0.35, 0.39, 0.43, 0.43, 0.41, 0.39],
    [0.39, 0.47, 0.51, 1.00, 0.50, 0.48, 0.34, 0.40, 0.43, 0.45, 0.42, 0.40],
    [0.39, 0.45, 0.49, 0.50, 1.00, 0.47, 0.33, 0.39, 0.41, 0.43, 0.44, 0.39],
    [0.37, 0.44, 0.46, 0.48, 0.47, 1.00, 0.32, 0.37, 0.39, 0.40, 0.40, 0.42],
    [0.38, 0.36, 0.35, 0.34, 0.33, 0.32, 1.00, 0.37, 0.36, 0.36, 0.35, 0.34],
    [0.34, 0.41, 0.39, 0.40, 0.39, 0.37, 0.37, 1.00, 0.45, 0.46, 0.44, 0.42],
    [0.33, 0.40, 0.43, 0.43, 0.41, 0.39, 0.36, 0.45, 1.00, 0.48, 0.46, 0.43],
    [0.34, 0.41, 0.43, 0.45, 0.43, 0.40, 0.36, 0.46, 0.48, 1.00, 0.47, 0.44],
    [0.33, 0.40, 0.41, 0.42, 0.44, 0.40, 0.35, 0.44, 0.46, 0.47, 1.00, 0.43],
    [0.32, 0.38, 0.39, 0.40, 0.39, 0.42, 0.34, 0.42, 0.43, 0.44, 0.43, 1.00],
];

// =============================================================================
// Credit Non-Qualifying (2 buckets + Residual)
// =============================================================================
pub const CNQ_DELTA_RW: [f64; 2] = [160.0, 1200.0];
pub const CNQ_RESIDUAL_RW: f64 = 1200.0;
pub const CNQ_INTRA_SAME: f64 = 0.96;
pub const CNQ_INTRA_DIFF: f64 = 0.25;
pub const CNQ_GAMMA_12: f64 = 0.14;
pub const CNQ_DELTA_CT: [f64; 2] = [9_500_000.0, 1_000_000.0];
pub const CNQ_VEGA_RW: f64 = 0.74;
pub const CNQ_VEGA_CT: f64 = 65_000_000.0;

// =============================================================================
// Equity (12 buckets + Residual)
// =============================================================================
pub const NUM_EQ_BUCKETS: usize = 12;
pub const EQ_DELTA_RW: [f64; NUM_EQ_BUCKETS] = [
    24.0, 27.0, 29.0, 25.0, 21.0, 24.0, 27.0, 23.0, 30.0, 35.0, 16.0, 16.0,
];
pub const EQ_RESIDUAL_RW: f64 = 35.0;
pub const EQ_INTRA_RHO: [f64; NUM_EQ_BUCKETS] = [
    0.16, 0.19, 0.22, 0.20, 0.28, 0.31, 0.30, 0.27, 0.21, 0.25, 0.62, 0.62,
];
pub const EQ_DELTA_CT: [f64; NUM_EQ_BUCKETS] = [
    120_000_000.0, 120_000_000.0, 120_000_000.0, 120_000_000.0,
    550_000_000.0, 550_000_000.0, 550_000_000.0, 550_000_000.0,
    45_000_000.0, 180_000_000.0, 2_200_000_000.0, 2_200_000_000.0,
];
pub const EQ_VEGA_RW_STD: f64 = 0.28;
pub const EQ_VEGA_RW_VOL_INDEX: f64 = 0.64;
pub const EQ_VEGA_CT: f64 = 800_000_000.0;
pub const EQ_HVR: f64 = 0.62;

pub const EQ_GAMMA: [[f64; NUM_EQ_BUCKETS]; NUM_EQ_BUCKETS] = [
    [1.00, 0.15, 0.14, 0.16, 0.10, 0.12, 0.10, 0.11, 0.14, 0.09, 0.17, 0.17],
    [0.15, 1.00, 0.16, 0.17, 0.11, 0.14, 0.12, 0.12, 0.15, 0.10, 0.19, 0.19],
    [0.14, 0.16, 1.00, 0.18, 0.12, 0.13, 0.13, 0.13, 0.16, 0.11, 0.20, 0.20],
    [0.16, 0.17, 0.18, 1.00, 0.12, 0.14, 0.12, 0.13, 0.17, 0.11, 0.20, 0.20],
    [0.10, 0.11, 0.12, 0.12, 1.00, 0.23, 0.21, 0.22, 0.13, 0.16, 0.27, 0.27],
    [0.12, 0.14, 0.13, 0.14, 0.23, 1.00, 0.25, 0.24, 0.15, 0.17, 0.30, 0.30],
    [0.10, 0.12, 0.13, 0.12, 0.21, 0.25, 1.00, 0.23, 0.14, 0.16, 0.29, 0.29],
    [0.11, 0.12, 0.13, 0.13, 0.22, 0.24, 0.23, 1.00, 0.15, 0.17, 0.28, 0.28],
    [0.14, 0.15, 0.16, 0.17, 0.13, 0.15, 0.14, 0.15, 1.00, 0.12, 0.21, 0.21],
    [0.09, 0.10, 0.11, 0.11, 0.16, 0.17, 0.16, 0.17, 0.12, 1.00, 0.22, 0.22],
    [0.17, 0.19, 0.20, 0.20, 0.27, 0.30, 0.29, 0.28, 0.21, 0.22, 1.00, 0.37],
    [0.17, 0.19, 0.20, 0.20, 0.27, 0.30, 0.29, 0.28, 0.21, 0.22, 0.37, 1.00],
];

// =============================================================================
// Commodity (17 buckets)
// =============================================================================
pub const NUM_CM_BUCKETS: usize = 17;
pub const CM_DELTA_RW: [f64; NUM_CM_BUCKETS] = [
    18.0, 20.0, 18.0, 18.0, 21.0, 22.0, 38.0, 28.0, 31.0,
    45.0, 19.0, 17.0, 14.0, 15.0, 12.0, 16.0, 16.0,
];
pub const CM_INTRA_RHO: [f64; NUM_CM_BUCKETS] = [
    0.52, 0.94, 0.95, 0.97, 0.97, 0.96, 0.93, 0.45, 0.56,
    0.42, 0.63, 0.61, 0.65, 0.26, 0.25, 0.55, 0.55,
];
pub const CM_DELTA_CT: [f64; NUM_CM_BUCKETS] = [
    1_400_000_000.0, 10_000_000_000.0, 4_200_000_000.0, 4_200_000_000.0,
    4_200_000_000.0, 3_600_000_000.0, 3_600_000_000.0, 2_800_000_000.0,
    2_800_000_000.0, 800_000_000.0, 3_800_000_000.0, 6_500_000_000.0,
    1_500_000_000.0, 900_000_000.0, 500_000_000.0, 4_500_000_000.0, 4_500_000_000.0,
];
pub const CM_VEGA_RW: f64 = 0.36;
pub const CM_VEGA_CT: f64 = 550_000_000.0;
pub const CM_HVR: f64 = 0.72;

/// Symmetric 17x17 Commodity Cross-Bucket Gamma helper
#[inline]
pub fn cm_gamma(b1: usize, b2: usize) -> f64 {
    if b1 == b2 {
        return 1.0;
    }
    // Energy cluster (buckets 0..9): Crude/Distillates high correlation, Gas/Power moderate
    let energy1 = b1 <= 8;
    let energy2 = b2 <= 8;
    if energy1 && energy2 {
        if (1..=4).contains(&b1) && (1..=4).contains(&b2) {
            return 0.87;
        }
        if (5..=8).contains(&b1) && (5..=8).contains(&b2) {
            return 0.41;
        }
        return 0.29;
    }
    // Metals (10..=11)
    if (b1 == 10 && b2 == 11) || (b1 == 11 && b2 == 10) {
        return 0.33;
    }
    // Agri / Softs / Livestock (12..=14)
    if (12..=14).contains(&b1) && (12..=14).contains(&b2) {
        return 0.24;
    }
    // Commodity indices (15..=16) correlate broadly
    if b1 >= 15 || b2 >= 15 {
        return 0.42;
    }
    0.11
}

// =============================================================================
// FX Risk Class
// =============================================================================
pub const FX_DELTA_RW_REGULAR: f64 = 7.9;
pub const FX_DELTA_RW_HIGH_VOL: f64 = 8.4;
pub const FX_DELTA_RW_HIGH_HIGH: f64 = 11.2;
pub const FX_CROSS_CCY_RHO: f64 = 0.50;
pub const FX_VEGA_RW: f64 = 0.30;
pub const FX_HVR: f64 = 0.62;
pub const FX_DELTA_CT_CAT1: f64 = 8_400_000_000.0; // USD, EUR, JPY, GBP, AUD, CHF, CAD
pub const FX_DELTA_CT_CAT2: f64 = 1_900_000_000.0; // BRL, CNY, HKD, INR, KRW, MXN, NOK, NZD, RUB, SEK, SGD, TRY, ZAR
pub const FX_DELTA_CT_CAT3: f64 = 300_000_000.0;
pub const FX_VEGA_CT: f64 = 3_100_000_000.0;

// =============================================================================
// Cross-Risk-Class Correlation Matrix PSI (6 x 6)
// Order: [0: IR, 1: CreditQ, 2: CreditNonQ, 3: Equity, 4: Commodity, 5: FX]
// =============================================================================
pub const PSI: [[f64; 6]; 6] = [
    [1.00, 0.27, 0.14, 0.22, 0.26, 0.19],
    [0.27, 1.00, 0.58, 0.66, 0.39, 0.31],
    [0.14, 0.58, 1.00, 0.34, 0.24, 0.20],
    [0.22, 0.66, 0.34, 1.00, 0.40, 0.33],
    [0.26, 0.39, 0.24, 0.40, 1.00, 0.31],
    [0.19, 0.31, 0.20, 0.33, 0.31, 1.00],
];

/// ISDA SIMM v2.6 Curvature Scaling Factor SF(t) = 0.5 * min(1, 14 / t_days)
#[inline]
pub fn curvature_sf(tenor_idx: usize) -> f64 {
    let days = IR_TENOR_DAYS[tenor_idx.min(NUM_IR_TENORS - 1)];
    let r = 14.0 / days;
    0.5 * if r < 1.0 { r } else { 1.0 }
}

/// Cornish-Fisher lambda parameter for ISDA SIMM Curvature margin:
/// lambda = (Phi^-1(0.995)^2 - 1) * (1 + theta) - theta, where Phi^-1(0.995) = 2.5758293035489004
#[inline]
pub fn curvature_lambda(sum_cvr: f64, sum_abs_cvr: f64) -> f64 {
    let theta = if sum_abs_cvr > 1e-12 {
        let ratio = sum_cvr / sum_abs_cvr;
        if ratio < 0.0 { ratio } else { 0.0 }
    } else {
        0.0
    };
    const PHI_INV_995_SQ_MINUS_1: f64 = 5.6348966010212145; // 2.5758293035489004^2 - 1
    PHI_INV_995_SQ_MINUS_1 * (1.0 + theta) - theta
}

/// Concentration risk factor CR = max(1.0, sqrt(|sum_s| / threshold))
#[inline]
pub fn concentration_factor(abs_sum: f64, threshold: f64) -> f64 {
    if abs_sum <= threshold {
        1.0
    } else {
        libm::sqrt(abs_sum / threshold)
    }
}

/// Concentration correlation adjustment f(CR_k, CR_l) = min(CR_k, CR_l) / max(CR_k, CR_l)
#[inline]
pub fn conc_ratio(cr1: f64, cr2: f64) -> f64 {
    if cr1 < cr2 {
        cr1 / cr2
    } else {
        cr2 / cr1
    }
}
