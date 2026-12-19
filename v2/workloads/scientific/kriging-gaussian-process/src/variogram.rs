use core::arch::wasm32::*;

#[derive(Clone, Copy)]
pub enum VariogramKind {
    Spherical,
    Exponential,
}

#[derive(Clone, Copy)]
pub struct VariogramModel {
    pub kind: VariogramKind,
    pub nugget: f64,
    pub sill: f64, // partial sill c1
    pub range: f64,
    pub wls_loss: f64,
}

impl VariogramModel {
    #[inline]
    pub fn semivariance(&self, h: f64) -> f64 {
        if h <= 1e-12 {
            return 0.0;
        }
        match self.kind {
            VariogramKind::Spherical => {
                if h >= self.range {
                    self.nugget + self.sill
                } else {
                    let u = h / self.range;
                    self.nugget + self.sill * (1.5 * u - 0.5 * u * u * u)
                }
            }
            VariogramKind::Exponential => {
                self.nugget + self.sill * (1.0 - libm::exp(-3.0 * h / self.range))
            }
        }
    }

    #[inline]
    pub fn covariance(&self, h: f64) -> f64 {
        let total_sill = self.nugget + self.sill;
        if h <= 1e-12 {
            total_sill
        } else {
            total_sill - self.semivariance(h)
        }
    }
}

pub struct EmpiricalBins {
    pub lag: Vec<f64>,
    pub gamma: Vec<f64>,
    pub counts: Vec<usize>,
}

/// Compute empirical Matheron semivariogram bins using SIMD128 distance pairs.
pub fn compute_empirical_variogram(
    xs: &[f64],
    ys: &[f64],
    zs: &[f64],
    max_dist: f64,
    n_bins: usize,
) -> EmpiricalBins {
    let n = xs.len();
    let bin_w = max_dist / (n_bins as f64);
    let mut sum_h = vec![0.0f64; n_bins];
    let mut sum_g = vec![0.0f64; n_bins];
    let mut counts = vec![0usize; n_bins];

    for i in 0..n {
        let xi = f64x2_splat(xs[i]);
        let yi = f64x2_splat(ys[i]);
        let zi = f64x2_splat(zs[i]);
        let mut j = i + 1;
        while j + 1 < n {
            let xj = unsafe { v128_load(xs.as_ptr().add(j) as *const v128) };
            let yj = unsafe { v128_load(ys.as_ptr().add(j) as *const v128) };
            let zj = unsafe { v128_load(zs.as_ptr().add(j) as *const v128) };

            let dx = f64x2_sub(xi, xj);
            let dy = f64x2_sub(yi, yj);
            let dz = f64x2_sub(zi, zj);
            let d2 = f64x2_add(f64x2_mul(dx, dx), f64x2_mul(dy, dy));
            let dist = f64x2_sqrt(d2);
            let sem = f64x2_mul(f64x2_splat(0.5), f64x2_mul(dz, dz));

            let h0 = f64x2_extract_lane::<0>(dist);
            let h1 = f64x2_extract_lane::<1>(dist);
            let g0 = f64x2_extract_lane::<0>(sem);
            let g1 = f64x2_extract_lane::<1>(sem);

            for &(h, g) in &[(h0, g0), (h1, g1)] {
                if h < max_dist {
                    let b = ((h / bin_w) as usize).min(n_bins - 1);
                    sum_h[b] += h;
                    sum_g[b] += g;
                    counts[b] += 1;
                }
            }
            j += 2;
        }
        while j < n {
            let dx = xs[i] - xs[j];
            let dy = ys[i] - ys[j];
            let dz = zs[i] - zs[j];
            let h = libm::sqrt(dx * dx + dy * dy);
            if h < max_dist {
                let b = ((h / bin_w) as usize).min(n_bins - 1);
                sum_h[b] += h;
                sum_g[b] += 0.5 * dz * dz;
                counts[b] += 1;
            }
            j += 1;
        }
    }

    let mut lag = Vec::with_capacity(n_bins);
    let mut gamma = Vec::with_capacity(n_bins);
    let mut valid_counts = Vec::with_capacity(n_bins);
    for b in 0..n_bins {
        if counts[b] >= 6 {
            let c = counts[b] as f64;
            lag.push(sum_h[b] / c);
            gamma.push(sum_g[b] / c);
            valid_counts.push(counts[b]);
        }
    }

    EmpiricalBins {
        lag,
        gamma,
        counts: valid_counts,
    }
}

fn cressie_wls_loss(bins: &EmpiricalBins, model: &VariogramModel) -> f64 {
    let mut loss = 0.0;
    for k in 0..bins.lag.len() {
        let g_hat = bins.gamma[k];
        let g_mod = model.semivariance(bins.lag[k]).max(1e-6);
        let diff = g_hat - g_mod;
        let w = (bins.counts[k] as f64) / (g_mod * g_mod);
        loss += w * diff * diff;
    }
    loss
}

/// Fit variogram parameters (nugget, sill, range) via multi-start grid + coordinate/Nelder-like refinement.
pub fn fit_variogram_wls(bins: &EmpiricalBins, sample_var: f64, max_dist: f64) -> VariogramModel {
    let mut best = VariogramModel {
        kind: VariogramKind::Spherical,
        nugget: 0.05 * sample_var,
        sill: 0.95 * sample_var,
        range: 0.5 * max_dist,
        wls_loss: f64::MAX,
    };

    for &kind in &[VariogramKind::Spherical, VariogramKind::Exponential] {
        // Coarse search over range and nugget fraction, then local coordinate refinement
        let mut local_best = VariogramModel {
            kind,
            nugget: 0.05 * sample_var,
            sill: 0.95 * sample_var,
            range: 0.5 * max_dist,
            wls_loss: f64::MAX,
        };

        for r_idx in 1..=12 {
            let range = max_dist * (0.12 + 0.08 * (r_idx as f64));
            for n_idx in 0..=6 {
                let nug_frac = (n_idx as f64) * 0.06;
                let nugget = nug_frac * sample_var;
                // Optimal partial sill for fixed (range, nugget) via 1D golden-like scan
                for s_idx in 4..=14 {
                    let sill = sample_var * (0.12 * (s_idx as f64));
                    let mut m = VariogramModel {
                        kind,
                        nugget,
                        sill,
                        range,
                        wls_loss: 0.0,
                    };
                    m.wls_loss = cressie_wls_loss(bins, &m);
                    if m.wls_loss < local_best.wls_loss {
                        local_best = m;
                    }
                }
            }
        }

        // Pattern search refinement around local_best
        let mut step_n = 0.05 * sample_var;
        let mut step_s = 0.08 * sample_var;
        let mut step_r = 0.06 * max_dist;
        for _ in 0..14 {
            let mut improved = false;
            for &(dn, ds, dr) in &[
                (step_n, 0.0, 0.0),
                (-step_n, 0.0, 0.0),
                (0.0, step_s, 0.0),
                (0.0, -step_s, 0.0),
                (0.0, 0.0, step_r),
                (0.0, 0.0, -step_r),
            ] {
                let cand_n = (local_best.nugget + dn).max(1e-4 * sample_var);
                let cand_s = (local_best.sill + ds).max(0.05 * sample_var);
                let cand_r = (local_best.range + dr).clamp(2.0, max_dist * 2.5);
                let mut m = VariogramModel {
                    kind,
                    nugget: cand_n,
                    sill: cand_s,
                    range: cand_r,
                    wls_loss: 0.0,
                };
                m.wls_loss = cressie_wls_loss(bins, &m);
                if m.wls_loss < local_best.wls_loss {
                    local_best = m;
                    improved = true;
                }
            }
            if !improved {
                step_n *= 0.55;
                step_s *= 0.55;
                step_r *= 0.55;
            }
        }

        if local_best.wls_loss < best.wls_loss {
            best = local_best;
        }
    }

    best
}
