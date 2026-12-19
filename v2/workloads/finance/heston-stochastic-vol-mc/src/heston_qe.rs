use core::arch::wasm32::*;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use xxhash_rust::xxh3::xxh3_64;

use crate::cos_ref::HestonParams;
use crate::simd_math::{exp_f32x4, hsum_f32x4, ln_f32x4, norm_invcdf_f32x4};

pub const NUM_CHUNKS: usize = 1024; // 1024 * 4 = 4096 paths per polarity -> 8192 antithetic paths
pub const NUM_STEPS: usize = 48;

#[derive(Clone, Copy)]
pub enum PayoffKind {
    EuropeanCall,
    EuropeanPut,
    UpAndOutCall { barrier: f32 },
    DownAndOutPut { barrier: f32 },
    ArithmeticAsianCall,
}

pub struct McResult {
    pub price: f64,
    pub std_err: f64,
    pub mean_terminal_var: f64,
    pub hit_rate: f64,
    pub buffer_digest: u64,
}

pub struct HestonSimBuffers {
    pub log_s: [v128; NUM_CHUNKS],
    pub var: [v128; NUM_CHUNKS],
    pub avg_s: [v128; NUM_CHUNKS],
    pub alive: [v128; NUM_CHUNKS],
    // Antithetic pair
    pub a_log_s: [v128; NUM_CHUNKS],
    pub a_var: [v128; NUM_CHUNKS],
    pub a_avg_s: [v128; NUM_CHUNKS],
    pub a_alive: [v128; NUM_CHUNKS],
}

impl HestonSimBuffers {
    pub fn new() -> Self {
        let z = f32x4_splat(0.0);
        Self {
            log_s: [z; NUM_CHUNKS],
            var: [z; NUM_CHUNKS],
            avg_s: [z; NUM_CHUNKS],
            alive: [z; NUM_CHUNKS],
            a_log_s: [z; NUM_CHUNKS],
            a_var: [z; NUM_CHUNKS],
            a_avg_s: [z; NUM_CHUNKS],
            a_alive: [z; NUM_CHUNKS],
        }
    }
}

#[inline(always)]
unsafe fn uniforms_from_chacha(rng: &mut ChaCha8Rng) -> v128 {
    let w0 = rng.next_u32();
    let w1 = rng.next_u32();
    let w2 = rng.next_u32();
    let w3 = rng.next_u32();
    // Map upper 24 bits into (0, 1) open interval
    let scale = 1.0_f32 / 16777216.0_f32;
    let u0 = ((w0 >> 8) as f32 + 0.5) * scale;
    let u1 = ((w1 >> 8) as f32 + 0.5) * scale;
    let u2 = ((w2 >> 8) as f32 + 0.5) * scale;
    let u3 = ((w3 >> 8) as f32 + 0.5) * scale;
    f32x4(u0, u1, u2, u3)
}

/// Andersen (2008) Quadratic-Exponential (QE-M) 4-lane SIMD128 Heston variance + log-spot step
#[inline(always)]
unsafe fn qe_step_4(
    log_s: v128,
    v_t: v128,
    uv: v128,
    zs: v128,
    zv: v128,
    dt: f32,
    drift_dt: f32,
    e_kdt: f32,
    theta: f32,
    xi: f32,
    c1: f32,
    c2: f32,
    k0_base: f32,
    k1: f32,
    k2: f32,
    k3: f32,
    k4: f32,
    a_coef: f32,
) -> (v128, v128) {
    let zero = f32x4_splat(0.0);
    let one = f32x4_splat(1.0);
    let two = f32x4_splat(2.0);
    let psi_c = f32x4_splat(1.5);

    // Conditional mean & variance of v_{t+dt} given v_t
    let v_pos = f32x4_max(v_t, zero);
    let m = f32x4_add(
        f32x4_splat(theta),
        f32x4_mul(f32x4_sub(v_pos, f32x4_splat(theta)), f32x4_splat(e_kdt)),
    );
    let m = f32x4_max(m, f32x4_splat(1e-8));
    let s2 = f32x4_add(
        f32x4_mul(v_pos, f32x4_splat(c1)),
        f32x4_splat(c2),
    );
    let psi = f32x4_div(s2, f32x4_mul(m, m));

    // Branch 1: Quadratic (psi <= 1.5) -> v_next = a * (b + Zv)^2
    let inv_psi2 = f32x4_div(two, f32x4_max(psi, f32x4_splat(1e-6)));
    let inner = f32x4_max(f32x4_mul(inv_psi2, f32x4_sub(inv_psi2, one)), zero);
    let b2 = f32x4_max(f32x4_add(f32x4_sub(inv_psi2, one), f32x4_sqrt(inner)), zero);
    let b = f32x4_sqrt(b2);
    let a_q = f32x4_div(m, f32x4_add(one, b2));
    let b_plus_z = f32x4_add(b, zv);
    let v_quad = f32x4_mul(a_q, f32x4_mul(b_plus_z, b_plus_z));

    // Branch 2: Exponential atom at 0 (psi > 1.5) -> v_next = (uv > p) ? ln((1-p)/(1-uv))/beta : 0
    let p_atom = f32x4_div(f32x4_sub(psi, one), f32x4_add(psi, one));
    let one_m_p = f32x4_max(f32x4_sub(one, p_atom), f32x4_splat(1e-6));
    let beta_exp = f32x4_div(one_m_p, m);
    let one_m_u = f32x4_max(f32x4_sub(one, uv), f32x4_splat(1e-7));
    let v_exp_raw = f32x4_div(ln_f32x4(f32x4_div(one_m_p, one_m_u)), beta_exp);
    let exp_nz = f32x4_gt(uv, p_atom);
    let v_exp = v128_bitselect(v_exp_raw, zero, exp_nz);

    let use_quad = f32x4_le(psi, psi_c);
    let v_next = v128_bitselect(v_quad, v_exp, use_quad);

    // Martingale correction K0* (Andersen 2008 eq. 33):
    // K0* = -ln(E[exp(A * v_next) | v_t]) - (K1 + 0.5 * K3) * v_t
    // where A = K2 + 0.5 * K4.
    let two_a_a = f32x4_min(
        f32x4_mul(f32x4_splat(2.0 * a_coef), a_q),
        f32x4_splat(0.95),
    );
    let one_m_2aa = f32x4_max(f32x4_sub(one, two_a_a), f32x4_splat(0.05));
    let k0_quad = f32x4_sub(
        f32x4_mul(f32x4_splat(0.5), ln_f32x4(one_m_2aa)),
        f32x4_div(f32x4_mul(f32x4_mul(f32x4_splat(a_coef), b2), a_q), one_m_2aa),
    );
    let denom_e = f32x4_max(f32x4_sub(beta_exp, f32x4_splat(a_coef)), f32x4_splat(1e-4));
    let m_exp = f32x4_add(p_atom, f32x4_div(f32x4_mul(beta_exp, one_m_p), denom_e));
    let k0_exp = f32x4_neg(ln_f32x4(f32x4_max(m_exp, f32x4_splat(1e-5))));

    let _ = k0_base;
    let k0_star = f32x4_sub(
        v128_bitselect(k0_quad, k0_exp, use_quad),
        f32x4_mul(f32x4_splat(k1 + 0.5 * k3), v_pos),
    );

    // Combine log-spot update:
    // X_{t+dt} = X_t + (r-q)*dt + K0* + K1*v_t + K2*v_next + sqrt(K3*v_t + K4*v_next) * Z_s
    let _ = (dt, xi);
    let diff_var = f32x4_max(
        f32x4_add(
            f32x4_mul(f32x4_splat(k3), v_pos),
            f32x4_mul(f32x4_splat(k4), v_next),
        ),
        zero,
    );
    let dx = f32x4_add(
        f32x4_add(
            f32x4_splat(drift_dt),
            f32x4_add(
                k0_star,
                f32x4_add(
                    f32x4_mul(f32x4_splat(k1), v_pos),
                    f32x4_mul(f32x4_splat(k2), v_next),
                ),
            ),
        ),
        f32x4_mul(f32x4_sqrt(diff_var), zs),
    );

    (f32x4_add(log_s, dx), v_next)
}

pub fn simulate_heston_qe(
    p: &HestonParams,
    strike: f64,
    payoff: PayoffKind,
    seed: u64,
    buf: &mut HestonSimBuffers,
) -> McResult {
    let dt = (p.t / (NUM_STEPS as f64)) as f32;
    let drift_dt = ((p.r - p.q) * (dt as f64)) as f32;
    let kappa = p.kappa as f32;
    let theta = p.theta as f32;
    let xi = p.xi as f32;
    let rho = p.rho as f32;

    let e_kdt = libm::exp(-p.kappa * (dt as f64)) as f32;
    let one_m_ekdt = 1.0_f32 - e_kdt;
    let c1 = (xi * xi * e_kdt / kappa) * one_m_ekdt;
    let c2 = (theta * xi * xi / (2.0 * kappa)) * one_m_ekdt * one_m_ekdt;

    // Gamma1 = Gamma2 = 0.5 central trapezoidal QE-M weights
    let gamma1 = 0.5_f32;
    let gamma2 = 0.5_f32;
    let k0_base = -(rho * kappa * theta / xi) * dt;
    let k1 = gamma1 * dt * (kappa * rho / xi - 0.5) - rho / xi;
    let k2 = gamma2 * dt * (kappa * rho / xi - 0.5) + rho / xi;
    let k3 = gamma1 * dt * (1.0 - rho * rho);
    let k4 = gamma2 * dt * (1.0 - rho * rho);
    // Martingale check constant A = K2 + 0.5 * K4
    let a_coef = k2 + 0.5 * k4;

    let log_s0 = libm::log(p.s0) as f32;
    let v0 = p.v0 as f32;

    unsafe {
        let init_x = f32x4_splat(log_s0);
        let init_v = f32x4_splat(v0);
        let init_s = f32x4_splat(p.s0 as f32);
        let init_alive = i32x4_splat(-1);

        for c in 0..NUM_CHUNKS {
            buf.log_s[c] = init_x;
            buf.var[c] = init_v;
            buf.avg_s[c] = init_s;
            buf.alive[c] = init_alive;

            buf.a_log_s[c] = init_x;
            buf.a_var[c] = init_v;
            buf.a_avg_s[c] = init_s;
            buf.a_alive[c] = init_alive;
        }

        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let one = f32x4_splat(1.0);

        for _step in 0..NUM_STEPS {
            for c in 0..NUM_CHUNKS {
                let uv = uniforms_from_chacha(&mut rng);
                let us = uniforms_from_chacha(&mut rng);
                let zv = norm_invcdf_f32x4(uv);
                let zs = norm_invcdf_f32x4(us);

                // Antithetic uniforms/normals
                let a_uv = f32x4_sub(one, uv);
                let a_zv = f32x4_neg(zv);
                let a_zs = f32x4_neg(zs);

                let (nx, nv) = qe_step_4(
                    buf.log_s[c],
                    buf.var[c],
                    uv,
                    zs,
                    zv,
                    dt,
                    drift_dt,
                    e_kdt,
                    theta,
                    xi,
                    c1,
                    c2,
                    k0_base,
                    k1,
                    k2,
                    k3,
                    k4,
                    a_coef,
                );
                let (ax, av) = qe_step_4(
                    buf.a_log_s[c],
                    buf.a_var[c],
                    a_uv,
                    a_zs,
                    a_zv,
                    dt,
                    drift_dt,
                    e_kdt,
                    theta,
                    xi,
                    c1,
                    c2,
                    k0_base,
                    k1,
                    k2,
                    k3,
                    k4,
                    a_coef,
                );

                buf.log_s[c] = nx;
                buf.var[c] = nv;
                buf.a_log_s[c] = ax;
                buf.a_var[c] = av;

                match payoff {
                    PayoffKind::UpAndOutCall { barrier } => {
                        let log_b = f32x4_splat(libm::log(barrier as f64) as f32);
                        buf.alive[c] = v128_and(buf.alive[c], f32x4_lt(nx, log_b));
                        buf.a_alive[c] = v128_and(buf.a_alive[c], f32x4_lt(ax, log_b));
                    }
                    PayoffKind::DownAndOutPut { barrier } => {
                        let log_b = f32x4_splat(libm::log(barrier as f64) as f32);
                        buf.alive[c] = v128_and(buf.alive[c], f32x4_gt(nx, log_b));
                        buf.a_alive[c] = v128_and(buf.a_alive[c], f32x4_gt(ax, log_b));
                    }
                    PayoffKind::ArithmeticAsianCall => {
                        buf.avg_s[c] = f32x4_add(buf.avg_s[c], exp_f32x4(nx));
                        buf.a_avg_s[c] = f32x4_add(buf.a_avg_s[c], exp_f32x4(ax));
                    }
                    _ => {}
                }
            }
        }

        // Compute discounted antithetic-paired payoffs and sample variance
        let k_vec = f32x4_splat(strike as f32);
        let zero = f32x4_splat(0.0);
        let inv_n_avg = f32x4_splat(1.0 / ((NUM_STEPS + 1) as f32));
        let df = libm::exp(-p.r * p.t);

        let mut sum_pay = 0.0_f64;
        let mut sum_pay2 = 0.0_f64;
        let mut sum_var = 0.0_f64;
        let mut alive_cnt = 0.0_f64;

        for c in 0..NUM_CHUNKS {
            let s_end = exp_f32x4(buf.log_s[c]);
            let a_end = exp_f32x4(buf.a_log_s[c]);
            sum_var += hsum_f32x4(buf.var[c]) + hsum_f32x4(buf.a_var[c]);

            let (pay_p, pay_a) = match payoff {
                PayoffKind::EuropeanCall => (
                    f32x4_max(f32x4_sub(s_end, k_vec), zero),
                    f32x4_max(f32x4_sub(a_end, k_vec), zero),
                ),
                PayoffKind::EuropeanPut => (
                    f32x4_max(f32x4_sub(k_vec, s_end), zero),
                    f32x4_max(f32x4_sub(k_vec, a_end), zero),
                ),
                PayoffKind::UpAndOutCall { .. } => {
                    let p0 = f32x4_max(f32x4_sub(s_end, k_vec), zero);
                    let p1 = f32x4_max(f32x4_sub(a_end, k_vec), zero);
                    let al0 = buf.alive[c];
                    let al1 = buf.a_alive[c];
                    alive_cnt += hsum_f32x4(v128_bitselect(one, zero, al0));
                    alive_cnt += hsum_f32x4(v128_bitselect(one, zero, al1));
                    (
                        v128_bitselect(p0, zero, al0),
                        v128_bitselect(p1, zero, al1),
                    )
                }
                PayoffKind::DownAndOutPut { .. } => {
                    let p0 = f32x4_max(f32x4_sub(k_vec, s_end), zero);
                    let p1 = f32x4_max(f32x4_sub(k_vec, a_end), zero);
                    let al0 = buf.alive[c];
                    let al1 = buf.a_alive[c];
                    alive_cnt += hsum_f32x4(v128_bitselect(one, zero, al0));
                    alive_cnt += hsum_f32x4(v128_bitselect(one, zero, al1));
                    (
                        v128_bitselect(p0, zero, al0),
                        v128_bitselect(p1, zero, al1),
                    )
                }
                PayoffKind::ArithmeticAsianCall => {
                    let avg0 = f32x4_mul(buf.avg_s[c], inv_n_avg);
                    let avg1 = f32x4_mul(buf.a_avg_s[c], inv_n_avg);
                    (
                        f32x4_max(f32x4_sub(avg0, k_vec), zero),
                        f32x4_max(f32x4_sub(avg1, k_vec), zero),
                    )
                }
            };

            let paired = f32x4_mul(f32x4_add(pay_p, pay_a), f32x4_splat(0.5));
            sum_pay += hsum_f32x4(paired);
            sum_pay2 += hsum_f32x4(f32x4_mul(paired, paired));
        }

        let n_pairs = (NUM_CHUNKS * 4) as f64;
        let mean_pay = sum_pay / n_pairs;
        let var_pay = (sum_pay2 / n_pairs - mean_pay * mean_pay).max(0.0);
        let price = df * mean_pay;
        let std_err = df * libm::sqrt(var_pay / n_pairs);

        let raw_bytes = core::slice::from_raw_parts(
            buf.log_s.as_ptr() as *const u8,
            core::mem::size_of::<[v128; NUM_CHUNKS]>(),
        );
        let digest = xxh3_64(raw_bytes);

        McResult {
            price,
            std_err,
            mean_terminal_var: sum_var / (2.0 * n_pairs),
            hit_rate: 1.0 - alive_cnt / (2.0 * n_pairs),
            buffer_digest: digest,
        }
    }
}
