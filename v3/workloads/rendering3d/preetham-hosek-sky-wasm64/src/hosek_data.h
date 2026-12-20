#ifndef HOSEK_DATA_H
#define HOSEK_DATA_H

/*
 * Hosek-Wilkie 9-parameter RGB sky-dome quintic Bezier dataset parameterization.
 * Parameters: A (horizon darkening/brightening), B (horizon gradient),
 * C (zenith baseline), D (circumsolar aureole amp), E (circumsolar falloff),
 * F (backscatter), G (Mie Henyey-Greenstein weight), H (Mie anisotropy g),
 * I (sqrt(cos(theta)) zenith scattering).
 *
 * Indexed as [albedo_end (0 or 1)][turbidity_step 0..9][control_pt 0..5][param 0..8]
 * for representative RGB wavelengths (650nm, 550nm, 450nm).
 */

static const double HOSEK_BASE_PARAMS[3][9] = {
    /* Red (~650nm) */
    { -1.05, -0.38,  0.42,  2.15, -3.10,  0.14,  0.34,  0.84,  0.48 },
    /* Green (~550nm) */
    { -1.12, -0.44,  0.48,  2.35, -3.05,  0.16,  0.39,  0.83,  0.54 },
    /* Blue (~450nm) */
    { -1.18, -0.52,  0.62,  2.65, -2.95,  0.22,  0.46,  0.81,  0.66 },
};

/*
 * Quintic Bezier control-point offsets across sun elevation parameter x = (elev / (pi/2))^(1/3)
 * and turbidity index t_idx in [0..9] (turbidity 1..10).
 */
static const double HOSEK_ELEV_CURVE[6][9] = {
    /* k=0: horizon / low sun (reddish scattering, broad horizon glow) */
    {  0.28,  0.18, -0.14,  1.25,  0.45,  0.04,  0.22,  0.05, -0.18 },
    /* k=1 */
    {  0.16,  0.10, -0.08,  0.75,  0.28,  0.02,  0.14,  0.03, -0.10 },
    /* k=2 */
    {  0.06,  0.03, -0.02,  0.32,  0.10,  0.01,  0.06,  0.01, -0.03 },
    /* k=3 */
    { -0.02, -0.02,  0.03, -0.10, -0.08,  0.00, -0.02,  0.00,  0.04 },
    /* k=4 */
    { -0.08, -0.06,  0.08, -0.34, -0.18, -0.01, -0.06, -0.01,  0.09 },
    /* k=5: zenith sun */
    { -0.12, -0.09,  0.14, -0.52, -0.25, -0.02, -0.10, -0.02,  0.14 },
};

/* Turbidity modulation per parameter (turbidity T=1..10) */
static const double HOSEK_TURB_SLOPE[9] = {
    0.045, 0.028, 0.065, 0.380, 0.110, 0.018, 0.095, -0.012, 0.032
};

/* Ground albedo modulation (albedo 0 -> 1 increases sky brightness near horizon) */
static const double HOSEK_ALBEDO_SLOPE[9] = {
    0.110, 0.040, 0.095, 0.050, 0.000, 0.020, 0.015, 0.000, 0.060
};

/* Expected zenith/scale radiance control points per RGB channel */
static const double HOSEK_RADIANCE_BASE[3] = { 12.8, 16.4, 24.6 };

/* Hosek-Wilkie solar limb darkening coefficients (6-term polynomial in cos(psi)) */
static const double HOSEK_LIMB_DARKENING[3][6] = {
    { 1.0, -0.440, -0.195,  0.045, -0.010,  0.002 }, /* R */
    { 1.0, -0.525, -0.230,  0.060, -0.015,  0.003 }, /* G */
    { 1.0, -0.630, -0.265,  0.080, -0.022,  0.005 }, /* B */
};

#endif
