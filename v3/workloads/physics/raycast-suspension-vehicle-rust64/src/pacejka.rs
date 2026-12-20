use libm::{atan, cos, sin, sqrt};

#[derive(Copy, Clone)]
pub struct PacejkaParams {
    pub bx: f64,
    pub cx: f64,
    pub dx: f64,
    pub ex: f64,
    pub by: f64,
    pub cy: f64,
    pub dy: f64,
    pub ey: f64,
    pub fz_nominal: f64,
    pub load_sensitivity: f64,
}

impl PacejkaParams {
    pub const fn sport_tire() -> Self {
        Self {
            bx: 11.2,
            cx: 1.65,
            dx: 1.15,
            ex: -0.35,
            by: 8.8,
            cy: 1.38,
            dy: 1.08,
            ey: -0.55,
            fz_nominal: 3800.0,
            load_sensitivity: 0.14,
        }
    }
}

#[inline]
pub fn magic_formula(x: f64, b: f64, c: f64, d: f64, e: f64) -> f64 {
    let bx = b * x;
    let phi = bx - e * (bx - atan(bx));
    d * sin(c * atan(phi))
}

#[inline]
pub fn eval_combined_tire(
    p: &PacejkaParams,
    fz: f64,
    slip_ratio: f64,
    slip_angle: f64,
    mu_surface: f64,
) -> (f64, f64) {
    if fz <= 1.0 {
        return (0.0, 0.0);
    }

    // Load sensitivity reduces peak effective mu at high vertical load
    let dfz = (fz - p.fz_nominal) / p.fz_nominal;
    let mut load_factor = 1.0 - p.load_sensitivity * dfz;
    if load_factor < 0.65 {
        load_factor = 0.65;
    } else if load_factor > 1.25 {
        load_factor = 1.25;
    }

    let mu_x = mu_surface * p.dx * load_factor;
    let mu_y = mu_surface * p.dy * load_factor;

    let fx_pure = fz * magic_formula(slip_ratio, p.bx, p.cx, mu_x, p.ex);
    let fy_pure = fz * magic_formula(slip_angle, p.by, p.cy, mu_y, p.ey);

    // Friction-ellipse combined slip weighting
    let k_norm = slip_ratio / 0.12;
    let a_norm = slip_angle / 0.16;
    let s_comb = sqrt(k_norm * k_norm + a_norm * a_norm);

    let (mut fx, mut fy) = if s_comb > 1e-6 {
        let wx = libm::fabs(k_norm) / s_comb;
        let wy = libm::fabs(a_norm) / s_comb;
        // Blend pure responses via friction-ellipse cosine weighting
        let cos_w = cos(0.5 * 3.141592653589793 * (1.0 - wx));
        let cos_wy = cos(0.5 * 3.141592653589793 * (1.0 - wy));
        (fx_pure * (0.35 + 0.65 * cos_w), fy_pure * (0.35 + 0.65 * cos_wy))
    } else {
        (fx_pure, fy_pure)
    };

    // Enforce strict combined friction circle limit
    let f_max = fz * (if mu_x > mu_y { mu_x } else { mu_y });
    let f_mag = sqrt(fx * fx + fy * fy);
    if f_mag > f_max && f_mag > 1e-9 {
        let scale = f_max / f_mag;
        fx *= scale;
        fy *= scale;
    }

    (fx, fy)
}
