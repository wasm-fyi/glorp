use alloc::vec::Vec;
use core::f64::consts::PI;
use num_complex::Complex64;

#[derive(Clone, Copy)]
pub enum Polarization {
    S, // TE
    P, // TM
}

#[derive(Clone, Copy)]
pub struct Dispersion {
    pub a: f64, // Cauchy A
    pub b: f64, // Cauchy B (nm^2)
    pub k0: f64,
    pub k_slope: f64,
}

impl Dispersion {
    pub const fn constant(n: f64, k: f64) -> Self {
        Self { a: n, b: 0.0, k0: k, k_slope: 0.0 }
    }

    pub const fn cauchy(a: f64, b: f64, k0: f64, k_slope: f64) -> Self {
        Self { a, b, k0, k_slope }
    }

    #[inline]
    pub fn index_at(&self, lambda_nm: f64) -> Complex64 {
        let n = self.a + self.b / (lambda_nm * lambda_nm);
        let k = (self.k0 + self.k_slope * (550.0 - lambda_nm) * 0.001).max(0.0);
        Complex64::new(n, k)
    }
}

#[derive(Clone, Copy)]
pub struct ThinLayer {
    pub material: Dispersion,
    pub thickness_nm: f64,
}

/// Complex 2x2 Abeles characteristic transfer matrix.
#[derive(Clone, Copy)]
pub struct Mat2c {
    pub m00: Complex64,
    pub m01: Complex64,
    pub m10: Complex64,
    pub m11: Complex64,
}

impl Mat2c {
    #[inline]
    pub fn identity() -> Self {
        let one = Complex64::new(1.0, 0.0);
        let zero = Complex64::new(0.0, 0.0);
        Self { m00: one, m01: zero, m10: zero, m11: one }
    }

    #[inline]
    pub fn mul(&self, rhs: &Self) -> Self {
        Self {
            m00: self.m00 * rhs.m00 + self.m01 * rhs.m10,
            m01: self.m00 * rhs.m01 + self.m01 * rhs.m11,
            m10: self.m10 * rhs.m00 + self.m11 * rhs.m10,
            m11: self.m10 * rhs.m01 + self.m11 * rhs.m11,
        }
    }
}

#[inline]
fn complex_sqrt_forward(z: Complex64) -> Complex64 {
    let s = z.sqrt();
    // Choose forward-propagating branch: Re >= 0, or if Re == 0 then Im >= 0
    if s.re < -1e-14 || (libm::fabs(s.re) <= 1e-14 && s.im < 0.0) {
        -s
    } else {
        s
    }
}

#[inline]
fn complex_cos_sin(z: Complex64) -> (Complex64, Complex64) {
    let sr = libm::sin(z.re);
    let cr = libm::cos(z.re);
    let si = libm::sinh(z.im);
    let ci = libm::cosh(z.im);
    let cos_z = Complex64::new(cr * ci, -sr * si);
    let sin_z = Complex64::new(sr * ci, cr * si);
    (cos_z, sin_z)
}

#[derive(Clone, Copy)]
pub struct OpticalResult {
    pub r_s: f64,
    pub r_p: f64,
    pub t_s: f64,
    pub t_p: f64,
    pub r_unpol: f64,
}

pub struct FilmStack {
    pub n_ambient: f64,
    pub substrate: Dispersion,
    pub layers: Vec<ThinLayer>,
}

impl FilmStack {
    pub fn new(n_ambient: f64, substrate: Dispersion) -> Self {
        Self {
            n_ambient,
            substrate,
            layers: Vec::new(),
        }
    }

    pub fn eval_polarization(
        &self,
        lambda_nm: f64,
        theta0_rad: f64,
        pol: Polarization,
    ) -> (f64, f64) {
        let n0 = Complex64::new(self.n_ambient, 0.0);
        let sin_t0 = libm::sin(theta0_rad);
        let cos_t0 = Complex64::new(libm::cos(theta0_rad), 0.0);
        let snell_invariant = self.n_ambient * sin_t0;
        let snell_sq = snell_invariant * snell_invariant;

        let eta0 = match pol {
            Polarization::S => n0 * cos_t0,
            Polarization::P => n0 / cos_t0,
        };

        let mut total = Mat2c::identity();
        let k_vac = 2.0 * PI / lambda_nm;
        let i_unit = Complex64::new(0.0, 1.0);

        for layer in &self.layers {
            let nj = layer.material.index_at(lambda_nm);
            let nj_sq = nj * nj;
            let cos_tj = complex_sqrt_forward(Complex64::new(1.0, 0.0) - Complex64::new(snell_sq, 0.0) / nj_sq);
            let delta = Complex64::new(k_vac * layer.thickness_nm, 0.0) * nj * cos_tj;
            let (cos_d, sin_d) = complex_cos_sin(delta);

            let eta_j = match pol {
                Polarization::S => nj * cos_tj,
                Polarization::P => nj / cos_tj,
            };

            let mj = Mat2c {
                m00: cos_d,
                m01: -i_unit * sin_d / eta_j,
                m10: -i_unit * eta_j * sin_d,
                m11: cos_d,
            };
            total = total.mul(&mj);
        }

        let ns = self.substrate.index_at(lambda_nm);
        let ns_sq = ns * ns;
        let cos_ts = complex_sqrt_forward(Complex64::new(1.0, 0.0) - Complex64::new(snell_sq, 0.0) / ns_sq);
        let eta_s = match pol {
            Polarization::S => ns * cos_ts,
            Polarization::P => ns / cos_ts,
        };

        let a = eta0 * total.m00 + eta0 * eta_s * total.m01;
        let b = total.m10 + eta_s * total.m11;
        let denom = a + b;
        let r_amp = (a - b) / denom;
        let t_amp = (2.0 * eta0) / denom;

        let refl = r_amp.norm_sqr();
        let trans = if eta0.re > 1e-12 && eta_s.re > 0.0 {
            (eta_s.re / eta0.re) * t_amp.norm_sqr()
        } else {
            0.0
        };
        (refl, trans)
    }

    pub fn eval(&self, lambda_nm: f64, theta0_rad: f64) -> OpticalResult {
        let (r_s, t_s) = self.eval_polarization(lambda_nm, theta0_rad, Polarization::S);
        let (r_p, t_p) = self.eval_polarization(lambda_nm, theta0_rad, Polarization::P);
        OpticalResult {
            r_s,
            r_p,
            t_s,
            t_p,
            r_unpol: 0.5 * (r_s + r_p),
        }
    }
}

/// Analytical single-layer lossless Airy reflectance formula for KAT verification.
pub fn airy_single_layer_reflectance(
    n0: f64,
    n1: f64,
    n2: f64,
    d1_nm: f64,
    lambda_nm: f64,
    theta0_rad: f64,
    pol: Polarization,
) -> f64 {
    let sin0 = libm::sin(theta0_rad);
    let cos0 = libm::cos(theta0_rad);
    let sin1 = (n0 / n1) * sin0;
    let cos1 = libm::sqrt((1.0 - sin1 * sin1).max(0.0));
    let sin2 = (n0 / n2) * sin0;
    let cos2 = libm::sqrt((1.0 - sin2 * sin2).max(0.0));

    let (r01, r12) = match pol {
        Polarization::S => (
            (n0 * cos0 - n1 * cos1) / (n0 * cos0 + n1 * cos1),
            (n1 * cos1 - n2 * cos2) / (n1 * cos1 + n2 * cos2),
        ),
        Polarization::P => (
            (n1 * cos0 - n0 * cos1) / (n1 * cos0 + n0 * cos1),
            (n2 * cos1 - n1 * cos2) / (n2 * cos1 + n1 * cos2),
        ),
    };

    let delta = (2.0 * PI / lambda_nm) * n1 * d1_nm * cos1;
    let c2d = libm::cos(2.0 * delta);
    let r01_2 = r01 * r01;
    let r12_2 = r12 * r12;
    let num = r01_2 + r12_2 + 2.0 * r01 * r12 * c2d;
    let den = 1.0 + r01_2 * r12_2 + 2.0 * r01 * r12 * c2d;
    num / den
}
