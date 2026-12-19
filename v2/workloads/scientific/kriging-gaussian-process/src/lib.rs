mod kriging;
mod variogram;

use kriging::KrigingSystem;
use nalgebra::DMatrix;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use variogram::{compute_empirical_variogram, fit_variogram_wls, VariogramKind, VariogramModel};
use xxhash_rust::xxh3::xxh3_64;

fn normal01(rng: &mut ChaCha8Rng) -> f64 {
    let u1 = (((rng.next_u64() >> 11) as f64) / 9007199254740992.0).clamp(1e-12, 1.0 - 1e-12);
    let u2 = ((rng.next_u64() >> 11) as f64) / 9007199254740992.0;
    libm::sqrt(-2.0 * libm::log(u1)) * libm::cos(6.283185307179586 * u2)
}

fn generate_geostatistical_field(
    n: usize,
    domain: f64,
    seed: u64,
) -> Option<(Vec<f64>, Vec<f64>, Vec<f64>)> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut xs = Vec::with_capacity(n);
    let mut ys = Vec::with_capacity(n);
    for _ in 0..n {
        let ux = ((rng.next_u64() >> 11) as f64) / 9007199254740992.0;
        let uy = ((rng.next_u64() >> 11) as f64) / 9007199254740992.0;
        xs.push(ux * domain);
        ys.push(uy * domain);
    }

    let true_model = VariogramModel {
        kind: VariogramKind::Spherical,
        nugget: 0.15,
        sill: 2.25,
        range: 36.0,
        wls_loss: 0.0,
    };

    let mut cov = DMatrix::<f64>::zeros(n, n);
    let c0 = true_model.covariance(0.0);
    for i in 0..n {
        cov[(i, i)] = c0 + 1e-8;
        for j in (i + 1)..n {
            let dx = xs[i] - xs[j];
            let dy = ys[i] - ys[j];
            let c = true_model.covariance(libm::sqrt(dx * dx + dy * dy));
            cov[(i, j)] = c;
            cov[(j, i)] = c;
        }
    }
    let chol = cov.cholesky()?;
    let l = chol.l();

    let mut eps = Vec::with_capacity(n);
    for _ in 0..n {
        eps.push(normal01(&mut rng));
    }
    let mut zs = vec![0.0f64; n];
    for i in 0..n {
        let mut val = 12.5; // unknown regional mean
        for j in 0..=i {
            val += l[(i, j)] * eps[j];
        }
        // Subtle deterministic spatial texture
        val += 0.15 * libm::sin(0.06 * xs[i]) * libm::cos(0.06 * ys[i]);
        zs[i] = val;
    }
    Some((xs, ys, zs))
}

#[inline]
fn quantize(x: f64, scale: f64) -> u64 {
    let s = x * scale;
    let r = if s >= 0.0 {
        (s + 0.5) as i64
    } else {
        (s - 0.5) as i64
    };
    r as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let n_obs = 96usize;
    let domain = 100.0f64;
    let Some((xs, ys, zs)) = generate_geostatistical_field(n_obs, domain, 0x4B52_4947_494E_4731)
    else {
        return 0xDEAD_0001;
    };

    let mean_z = zs.iter().sum::<f64>() / (n_obs as f64);
    let sample_var = zs
        .iter()
        .map(|&z| (z - mean_z) * (z - mean_z))
        .sum::<f64>()
        / ((n_obs - 1) as f64);

    let max_lag_dist = 75.0;
    let bins = compute_empirical_variogram(&xs, &ys, &zs, max_lag_dist, 14);
    let fitted = fit_variogram_wls(&bins, sample_var, max_lag_dist);

    let Some(ks) = KrigingSystem::build(xs, ys, zs, fitted) else {
        return 0xDEAD_0002;
    };

    let Some((loocv_rmse, loocv_msse)) = ks.loocv_metrics() else {
        return 0xDEAD_0003;
    };

    let mut hash_vals = Vec::<u64>::with_capacity(640);
    hash_vals.push(quantize(fitted.nugget, 1e6));
    hash_vals.push(quantize(fitted.sill, 1e6));
    hash_vals.push(quantize(fitted.range, 1e6));
    hash_vals.push(quantize(fitted.wls_loss, 1e4));
    hash_vals.push(quantize(ks.gp_mean, 1e6));
    hash_vals.push(quantize(loocv_rmse, 1e6));
    hash_vals.push(quantize(loocv_msse, 1e6));

    // Predict on a 24x24 spatial grid and verify Ordinary Kriging == GLS-mean GP equivalence
    let grid = 24usize;
    let mut cov_buf = vec![0.0f64; n_obs + 1];
    for gy in 0..grid {
        let py = (gy as f64 + 0.5) * (domain / (grid as f64));
        for gx in 0..grid {
            let px = (gx as f64 + 0.5) * (domain / (grid as f64));
            let (ok_pred, ok_var, gp_pred) = ks.predict(px, py, &mut cov_buf);
            if libm::fabs(ok_pred - gp_pred) > 1e-6 || ok_var < -1e-9 {
                return 0xDEAD_0004;
            }
            hash_vals.push(quantize(ok_pred, 1e6));
            hash_vals.push(quantize(ok_var, 1e6));
        }
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(
            hash_vals.as_ptr() as *const u8,
            hash_vals.len() * core::mem::size_of::<u64>(),
        )
    };
    xxh3_64(bytes)
}
