use libm::{exp, log};

/// Supported currencies in the multi-currency XVA simulation.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Currency {
    USD = 0,
    EUR = 1,
    JPY = 2,
}

/// Piecewise-flat forward yield curve supporting discount factor queries and
/// instantaneous forward rates for Hull-White 1-Factor calibration.
#[derive(Clone)]
pub struct YieldCurve {
    pub tenors: [f64; 10],
    pub zero_rates: [f64; 10],
    pub shift_bp: f64,
}

impl YieldCurve {
    pub fn usd_sofr() -> Self {
        Self {
            tenors: [0.0833, 0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 15.0],
            zero_rates: [
                0.0525, 0.0518, 0.0505, 0.0482, 0.0450, 0.0432, 0.0418, 0.0415, 0.0422, 0.0430,
            ],
            shift_bp: 0.0,
        }
    }

    pub fn eur_estr() -> Self {
        Self {
            tenors: [0.0833, 0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 15.0],
            zero_rates: [
                0.0365, 0.0358, 0.0344, 0.0320, 0.0295, 0.0282, 0.0278, 0.0284, 0.0295, 0.0308,
            ],
            shift_bp: 0.0,
        }
    }

    pub fn jpy_tona() -> Self {
        Self {
            tenors: [0.0833, 0.25, 0.5, 1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 15.0],
            zero_rates: [
                0.0025, 0.0032, 0.0040, 0.0052, 0.0068, 0.0080, 0.0098, 0.0115, 0.0138, 0.0165,
            ],
            shift_bp: 0.0,
        }
    }

    pub fn with_parallel_shift(&self, bp: f64) -> Self {
        let mut c = self.clone();
        c.shift_bp += bp;
        c
    }

    /// Linearly interpolated continuously compounded zero rate z(t).
    pub fn zero_rate(&self, t: f64) -> f64 {
        let shift = self.shift_bp * 1e-4;
        if t <= self.tenors[0] {
            return self.zero_rates[0] + shift;
        }
        let last = self.tenors.len() - 1;
        if t >= self.tenors[last] {
            return self.zero_rates[last] + shift;
        }
        for i in 0..last {
            if t >= self.tenors[i] && t <= self.tenors[i + 1] {
                let w = (t - self.tenors[i]) / (self.tenors[i + 1] - self.tenors[i]);
                return self.zero_rates[i] * (1.0 - w) + self.zero_rates[i + 1] * w + shift;
            }
        }
        self.zero_rates[last] + shift
    }

    /// Initial zero-coupon bond price P(0, t) = exp(-z(t) * t).
    #[inline]
    pub fn discount(&self, t: f64) -> f64 {
        if t <= 0.0 {
            return 1.0;
        }
        exp(-self.zero_rate(t) * t)
    }

    /// Instantaneous market forward rate f^M(0, t) = -d/dt ln P(0, t).
    #[inline]
    pub fn inst_forward(&self, t: f64) -> f64 {
        let dt = 1e-4;
        let t0 = if t > dt { t - dt } else { 0.0 };
        let t1 = t + dt;
        let p0 = self.discount(t0);
        let p1 = self.discount(t1);
        -(log(p1) - log(p0)) / (t1 - t0)
    }
}

/// Piecewise-constant hazard-rate credit curve bootstrapped from CDS par spreads.
#[derive(Clone)]
pub struct CreditCurve {
    pub tenors: [f64; 6],
    pub hazards: [f64; 6],
    pub recovery: f64,
    pub wwr_beta: f64, // Wrong-Way Risk sensitivity to credit factor
}

impl CreditCurve {
    /// Bootstraps piecewise-constant hazard rates from market CDS par spreads (in bps)
    /// using an iterative survival-weighted protection/premium leg bootstrap.
    pub fn bootstrap_from_cds(
        tenors: [f64; 6],
        spreads_bp: [f64; 6],
        recovery: f64,
        wwr_beta: f64,
        disc: &YieldCurve,
    ) -> Self {
        let lgd = 1.0 - recovery;
        let mut hazards = [0.0f64; 6];
        let mut cum_h = 0.0f64;
        let mut prev_t = 0.0f64;

        for k in 0..6 {
            let t_end = tenors[k];
            let s = spreads_bp[k] * 1e-4;
            // Start with credit triangle approximation h ≈ s / LGD, refine via Newton steps
            let mut h = (s / lgd).max(1e-5);
            for _ in 0..6 {
                let (prot, prem, dprot, dprem) =
                    Self::cds_legs(t_end, prev_t, cum_h, h, lgd, disc, &tenors[..k], &hazards[..k]);
                let f = prot - s * prem;
                let df = dprot - s * dprem;
                if df.abs() > 1e-14 {
                    h = (h - f / df).clamp(1e-5, 2.0);
                }
            }
            hazards[k] = h;
            cum_h += h * (t_end - prev_t);
            prev_t = t_end;
        }

        Self {
            tenors,
            hazards,
            recovery,
            wwr_beta,
        }
    }

    fn cds_legs(
        t_end: f64,
        t_last: f64,
        cum_h_prev: f64,
        h_curr: f64,
        lgd: f64,
        disc: &YieldCurve,
        prev_tenors: &[f64],
        prev_hazards: &[f64],
    ) -> (f64, f64, f64, f64) {
        // Quarterly integration grid up to t_end
        let steps = ((t_end * 4.0) as usize).max(1);
        let dt = t_end / (steps as f64);
        let mut prot = 0.0;
        let mut prem = 0.0;
        let mut dprot = 0.0;
        let mut dprem = 0.0;

        let surv_at = |t: f64| -> (f64, f64) {
            if t <= t_last {
                let mut ch = 0.0;
                let mut p = 0.0;
                for i in 0..prev_tenors.len() {
                    let seg_end = prev_tenors[i].min(t);
                    if seg_end > p {
                        ch += prev_hazards[i] * (seg_end - p);
                        p = seg_end;
                    }
                }
                (exp(-ch), 0.0)
            } else {
                let dt_seg = t - t_last;
                let q = exp(-(cum_h_prev + h_curr * dt_seg));
                (q, -dt_seg * q)
            }
        };

        let mut q_prev = 1.0;
        let mut dq_prev = 0.0;
        for step in 1..=steps {
            let t = (step as f64) * dt;
            let t_mid = t - 0.5 * dt;
            let df_end = disc.discount(t);
            let df_mid = disc.discount(t_mid);
            let (q_cur, dq_cur) = surv_at(t);
            let dpd = q_prev - q_cur;
            let ddpd = dq_prev - dq_cur;

            prot += lgd * df_mid * dpd;
            dprot += lgd * df_mid * ddpd;

            // Premium leg including accrued-on-default
            prem += dt * df_end * q_cur + 0.5 * dt * df_mid * dpd;
            dprem += dt * df_end * dq_cur + 0.5 * dt * df_mid * ddpd;

            q_prev = q_cur;
            dq_prev = dq_cur;
        }
        (prot, prem, dprot, dprem)
    }

    /// Cumulative hazard H(t) = ∫_0^t λ(u) du.
    pub fn cum_hazard(&self, t: f64) -> f64 {
        if t <= 0.0 {
            return 0.0;
        }
        let mut ch = 0.0;
        let mut prev = 0.0;
        for i in 0..self.tenors.len() {
            if t <= self.tenors[i] {
                ch += self.hazards[i] * (t - prev);
                return ch;
            }
            ch += self.hazards[i] * (self.tenors[i] - prev);
            prev = self.tenors[i];
        }
        ch + self.hazards[self.tenors.len() - 1] * (t - prev)
    }

    #[inline]
    pub fn survival(&self, t: f64) -> f64 {
        exp(-self.cum_hazard(t))
    }

    #[inline]
    pub fn hazard_at(&self, t: f64) -> f64 {
        for i in 0..self.tenors.len() {
            if t <= self.tenors[i] {
                return self.hazards[i];
            }
        }
        self.hazards[self.tenors.len() - 1]
    }
}

/// Hull-White 1-Factor short-rate parameters for one currency.
#[derive(Clone, Copy)]
pub struct Hw1fParams {
    pub a: f64,     // mean reversion speed
    pub sigma: f64, // short-rate volatility
}

impl Hw1fParams {
    #[inline]
    pub fn b_factor(&self, t: f64, cap_t: f64) -> f64 {
        let tau = (cap_t - t).max(0.0);
        if self.a.abs() < 1e-8 {
            tau
        } else {
            (1.0 - exp(-self.a * tau)) / self.a
        }
    }

    /// Exact Hull-White 1F zero-coupon bond price P(t, T) given short-rate state r(t).
    #[inline]
    pub fn zcb_price(&self, curve: &YieldCurve, t: f64, cap_t: f64, r_t: f64) -> f64 {
        if cap_t <= t {
            return 1.0;
        }
        let p0_t = curve.discount(t);
        let p0_cap_t = curve.discount(cap_t);
        let f0_t = curve.inst_forward(t);
        let b = self.b_factor(t, cap_t);
        let var_term = (self.sigma * self.sigma / (4.0 * self.a)) * (1.0 - exp(-2.0 * self.a * t)) * b * b;
        let ln_a = log(p0_cap_t / p0_t) + b * f0_t - var_term;
        exp(ln_a - b * r_t)
    }

    /// Deterministic drift shift φ(t) so r(t) = x(t) + φ(t) matches initial discount curve.
    #[inline]
    pub fn phi(&self, curve: &YieldCurve, t: f64) -> f64 {
        let f0_t = curve.inst_forward(t);
        let e = 1.0 - exp(-self.a * t);
        let sig_over_a = self.sigma / self.a;
        f0_t + 0.5 * sig_over_a * sig_over_a * e * e
    }
}
