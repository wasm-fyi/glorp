// 2-RC Thevenin equivalent-circuit Li-ion battery cell model (21700 NMC cell, 5.0 Ah)

pub const OCV_LUT_LEN: usize = 21; // SoC = 0.00, 0.05, ..., 1.00

pub static OCV_LUT: [f64; OCV_LUT_LEN] = [
    2.850, 3.180, 3.360, 3.455, 3.515,
    3.560, 3.600, 3.635, 3.670, 3.705,
    3.742, 3.782, 3.825, 3.872, 3.922,
    3.972, 4.022, 4.070, 4.115, 4.158,
    4.200,
];

#[derive(Clone, Copy)]
pub struct RcParams {
    pub r0: f64,
    pub r1: f64,
    pub c1: f64,
    pub r2: f64,
    pub c2: f64,
    pub q_nom_coulombs: f64,
    pub eta_coulombic: f64,
}

#[inline]
pub fn clamp_soc(soc: f64) -> f64 {
    if soc < 0.0 {
        0.0
    } else if soc > 1.0 {
        1.0
    } else {
        soc
    }
}

/// Evaluates Open-Circuit Voltage OCV(SoC) and analytical slope dOCV/dSoC.
pub fn ocv_and_slope(soc_in: f64) -> (f64, f64) {
    let soc = clamp_soc(soc_in);
    let scaled = soc * ((OCV_LUT_LEN - 1) as f64);
    let mut idx = scaled as usize;
    if idx >= OCV_LUT_LEN - 1 {
        idx = OCV_LUT_LEN - 2;
    }
    let frac = scaled - (idx as f64);
    let v0 = OCV_LUT[idx];
    let v1 = OCV_LUT[idx + 1];
    let d_soc = 1.0 / ((OCV_LUT_LEN - 1) as f64);
    let ocv = v0 + (v1 - v0) * frac;
    let slope = (v1 - v0) / d_soc;
    (ocv, slope)
}

/// SoC- and temperature-dependent 2-RC Thevenin circuit parameters.
pub fn cell_rc_params(soc_in: f64, temp_c: f64) -> RcParams {
    let soc = clamp_soc(soc_in);
    // Low-temperature and low-SoC impedance rise (Arrhenius-like multiplier)
    let temp_factor = libm::exp(0.022 * (25.0 - temp_c));
    let low_soc_rise = 1.0 + 0.45 * libm::exp(-8.0 * soc);

    RcParams {
        r0: 0.018 * temp_factor * low_soc_rise,
        r1: 0.012 * temp_factor * (0.85 + 0.30 * (1.0 - soc)),
        c1: 680.0,
        r2: 0.022 * temp_factor * (0.90 + 0.40 * (1.0 - soc)),
        c2: 4200.0,
        q_nom_coulombs: 5.0 * 3600.0, // 18,000 C (5.0 Ah)
        eta_coulombic: 0.998,
    }
}
