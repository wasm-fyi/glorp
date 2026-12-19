use core::arch::wasm32::*;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;

const L: usize = 64;
const N_SPINS: usize = L * L;

/// Fast deterministic SplitMix64 for vectorized sublattice spin trials,
/// seeded per sweep from ChaCha8Rng.
#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

/// Boltzmann acceptance LUT for J = 1 on a 2D square lattice:
/// dE in {-8, -4, 0, +4, +8} -> index (dE + 8) >> 2 in 0..=4.
/// Actually we only inspect dE = +4 and dE = +8 using u64 thresholds.
struct BoltzmannLut {
    prob_d4: u64,
    prob_d8: u64,
}

impl BoltzmannLut {
    fn new(temp: f64) -> Self {
        let beta = 1.0 / temp;
        let p4 = libm::exp(-4.0 * beta);
        let p8 = libm::exp(-8.0 * beta);
        Self {
            prob_d4: (p4 * (u64::MAX as f64)) as u64,
            prob_d8: (p8 * (u64::MAX as f64)) as u64,
        }
    }
}

/// Compute total magnetization and energy using SIMD128 i8x16 / i16x8 / i32x4 reductions.
#[inline]
fn measure_magnetization_and_energy(spins: &[i8; N_SPINS]) -> (i32, i32) {
    let mut mag_acc = i32x4_splat(0);
    let mut bond_acc = i32x4_splat(0);

    for y in 0..L {
        let row = y * L;
        let row_dn = ((y + 1) & (L - 1)) * L;
        for x_blk in (0..L).step_by(16) {
            // Load 16 spins in current row and row below
            let s_vec = unsafe { v128_load(spins.as_ptr().add(row + x_blk) as *const v128) };
            let s_dn = unsafe { v128_load(spins.as_ptr().add(row_dn + x_blk) as *const v128) };

            // Right neighbor with wrap-around at x_blk + 16
            let mut right_buf = [0i8; 16];
            if x_blk + 16 < L {
                right_buf.copy_from_slice(&spins[row + x_blk + 1..row + x_blk + 17]);
            } else {
                right_buf[..15].copy_from_slice(&spins[row + x_blk + 1..row + L]);
                right_buf[15] = spins[row];
            }
            let s_rt = unsafe { v128_load(right_buf.as_ptr() as *const v128) };

            // Widen spins to i16x8 for exact magnetization and product accumulation
            let s_lo = i16x8_extend_low_i8x16(s_vec);
            let s_hi = i16x8_extend_high_i8x16(s_vec);
            mag_acc = i32x4_add(mag_acc, i32x4_extadd_pairwise_i16x8(i16x8_add(s_lo, s_hi)));

            let dn_lo = i16x8_extend_low_i8x16(s_dn);
            let dn_hi = i16x8_extend_high_i8x16(s_dn);
            let rt_lo = i16x8_extend_low_i8x16(s_rt);
            let rt_hi = i16x8_extend_high_i8x16(s_rt);

            let prod_lo = i16x8_mul(s_lo, i16x8_add(dn_lo, rt_lo));
            let prod_hi = i16x8_mul(s_hi, i16x8_add(dn_hi, rt_hi));
            bond_acc = i32x4_add(bond_acc, i32x4_extadd_pairwise_i16x8(prod_lo));
            bond_acc = i32x4_add(bond_acc, i32x4_extadd_pairwise_i16x8(prod_hi));
        }
    }

    let mag = i32x4_extract_lane::<0>(mag_acc)
        + i32x4_extract_lane::<1>(mag_acc)
        + i32x4_extract_lane::<2>(mag_acc)
        + i32x4_extract_lane::<3>(mag_acc);
    let bond = i32x4_extract_lane::<0>(bond_acc)
        + i32x4_extract_lane::<1>(bond_acc)
        + i32x4_extract_lane::<2>(bond_acc)
        + i32x4_extract_lane::<3>(bond_acc);
    (mag, -bond)
}

/// One full checkerboard Metropolis sweep (all red sites, then all black sites).
fn checkerboard_sweep(spins: &mut [i8; N_SPINS], lut: &BoltzmannLut, prng: &mut u64) {
    for parity in 0..2usize {
        for y in 0..L {
            let y_up = ((y + L - 1) & (L - 1)) * L;
            let y_dn = ((y + 1) & (L - 1)) * L;
            let row = y * L;
            let mut x = (y ^ parity) & 1;
            while x < L {
                let xm = (x + L - 1) & (L - 1);
                let xp = (x + 1) & (L - 1);
                let s = spins[row + x] as i32;
                let nb_sum = spins[y_up + x] as i32
                    + spins[y_dn + x] as i32
                    + spins[row + xm] as i32
                    + spins[row + xp] as i32;
                let de = 2 * s * nb_sum; // in {-8, -4, 0, 4, 8}
                let flip = if de <= 0 {
                    true
                } else {
                    let r = splitmix64(prng);
                    let thresh = if de == 4 { lut.prob_d4 } else { lut.prob_d8 };
                    r < thresh
                };
                if flip {
                    spins[row + x] = (-s) as i8;
                }
                x += 2;
            }
        }
    }
}

struct ThermalStats {
    mean_abs_m: f64,
    mean_e: f64,
    chi: f64,
    cv: f64,
    binder_u4: f64,
}

fn simulate_temperature(
    spins: &mut [i8; N_SPINS],
    temp: f64,
    therm_sweeps: usize,
    sample_sweeps: usize,
    rng: &mut ChaCha8Rng,
) -> ThermalStats {
    let lut = BoltzmannLut::new(temp);
    let mut prng_state = rng.next_u64();

    for _ in 0..therm_sweeps {
        checkerboard_sweep(spins, &lut, &mut prng_state);
    }

    let mut sum_abs_m = 0.0f64;
    let mut sum_m2 = 0.0f64;
    let mut sum_m4 = 0.0f64;
    let mut sum_e = 0.0f64;
    let mut sum_e2 = 0.0f64;

    let inv_n = 1.0 / (N_SPINS as f64);
    for _ in 0..sample_sweeps {
        checkerboard_sweep(spins, &lut, &mut prng_state);
        let (mag, eng) = measure_magnetization_and_energy(spins);
        let m = (mag as f64) * inv_n;
        let m2 = m * m;
        let e = (eng as f64) * inv_n;
        sum_abs_m += libm::fabs(m);
        sum_m2 += m2;
        sum_m4 += m2 * m2;
        sum_e += e;
        sum_e2 += e * e;
    }

    let inv_s = 1.0 / (sample_sweeps as f64);
    let mean_abs_m = sum_abs_m * inv_s;
    let mean_m2 = sum_m2 * inv_s;
    let mean_m4 = sum_m4 * inv_s;
    let mean_e = sum_e * inv_s;
    let mean_e2 = sum_e2 * inv_s;
    let beta = 1.0 / temp;

    ThermalStats {
        mean_abs_m,
        mean_e,
        chi: beta * (N_SPINS as f64) * (mean_m2 - mean_abs_m * mean_abs_m),
        cv: beta * beta * (N_SPINS as f64) * (mean_e2 - mean_e * mean_e),
        binder_u4: if mean_m2 > 1e-12 {
            1.0 - mean_m4 / (3.0 * mean_m2 * mean_m2)
        } else {
            0.0
        },
    }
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
    let mut rng = ChaCha8Rng::seed_from_u64(0x4953_494E_4732_444D);
    let mut spins = [1i8; N_SPINS];

    // Ordered start at T = 1.80, then heat through T_c = 2.2691853 and T = 2.80
    let temps = [1.80, 2.269185314213022, 2.80];
    let mut hash_buf = [0u64; 18];

    for (idx, &temp) in temps.iter().enumerate() {
        // Re-seed high-T runs from random configuration at T=2.80 to avoid hysteresis bias
        if idx == 2 {
            for s in spins.iter_mut() {
                *s = if (rng.next_u32() & 1) == 0 { 1 } else { -1 };
            }
        }
        let st = simulate_temperature(&mut spins, temp, 40, 80, &mut rng);

        // Physics sanity checks
        if idx == 0 && (st.mean_abs_m < 0.85 || st.mean_e > -1.65) {
            return 0xDEAD_0001;
        }
        if idx == 2 && st.mean_abs_m > 0.35 {
            return 0xDEAD_0002;
        }

        let base = idx * 6;
        hash_buf[base] = quantize(st.mean_abs_m, 1e6);
        hash_buf[base + 1] = quantize(st.mean_e, 1e6);
        hash_buf[base + 2] = quantize(st.chi, 1e5);
        hash_buf[base + 3] = quantize(st.cv, 1e5);
        hash_buf[base + 4] = quantize(st.binder_u4, 1e6);
        hash_buf[base + 5] = xxh3_64(unsafe {
            core::slice::from_raw_parts(spins.as_ptr() as *const u8, N_SPINS)
        });
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(hash_buf.as_ptr() as *const u8, core::mem::size_of_val(&hash_buf))
    };
    xxh3_64(bytes)
}
