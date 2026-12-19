#![no_std]

mod ladder;

use core::arch::wasm32::*;
use core::panic::PanicInfo;
use ladder::MoogLadderQuad;
use xxhash_rust::xxh3::xxh3_64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

const SAMPLE_RATE: f32 = 44100.0;
const BLOCK_LEN: usize = 4096;

#[inline(always)]
unsafe fn saturating_pcm16_pack(v: v128) -> u64 {
    let scale = f32x4_splat(32767.0);
    let lo = f32x4_splat(-32767.0);
    let hi = f32x4_splat(32767.0);
    let clamped = f32x4_min(f32x4_max(f32x4_mul(v, scale), lo), hi);
    // Uses Wasm saturating float-to-int instruction i32x4.trunc_sat_f32x4_s
    let iv = i32x4_trunc_sat_f32x4(clamped);
    let c0 = (i32x4_extract_lane::<0>(iv) as i16) as u16 as u64;
    let c1 = (i32x4_extract_lane::<1>(iv) as i16) as u16 as u64;
    let c2 = (i32x4_extract_lane::<2>(iv) as i16) as u16 as u64;
    let c3 = (i32x4_extract_lane::<3>(iv) as i16) as u16 as u64;
    (c0 << 48) | (c1 << 32) | (c2 << 16) | c3
}

unsafe fn verify_kat() -> u64 {
    let mut flt = MoogLadderQuad::new(SAMPLE_RATE);

    // KAT 1: 4-pole 24 dB/oct attenuation check (150 Hz passband vs 8000 Hz stopband at fc=400 Hz)
    flt.set_params([400.0; 4], [0.0; 4], [1.0; 4]);
    let mut prev = f32x4_splat(0.0);
    let mut e_low = 0.0f32;
    let mut e_high = 0.0f32;
    for n in 0..1024 {
        let t = (n as f32) / SAMPLE_RATE;
        let x_low = 0.4 * libm::sinf(2.0 * core::f32::consts::PI * 150.0 * t);
        let x_high = 0.4 * libm::sinf(2.0 * core::f32::consts::PI * 8000.0 * t);
        let x = f32x4(x_low, x_high, x_low, x_high);
        let y = flt.process_quad(prev, x);
        prev = x;
        if n >= 512 {
            let yl = f32x4_extract_lane::<0>(y);
            let yh = f32x4_extract_lane::<1>(y);
            e_low += yl * yl;
            e_high += yh * yh;
        }
    }
    if !(e_low > e_high * 100.0) {
        return 0xDEAD0001;
    }

    // KAT 2: Self-oscillation stability with resonance=0.995 from tiny impulse
    flt.reset();
    flt.set_params([600.0, 1100.0, 1800.0, 2600.0], [0.995; 4], [1.0; 4]);
    prev = f32x4_splat(0.0);
    let mut tail_energy = 0.0f32;
    for n in 0..2048 {
        let x = if n == 0 {
            f32x4_splat(0.02)
        } else {
            f32x4_splat(0.0)
        };
        let y = flt.process_quad(prev, x);
        prev = x;
        if n >= 1536 {
            let v0 = f32x4_extract_lane::<0>(y);
            if !v0.is_finite() {
                return 0xDEAD0002;
            }
            tail_energy += v0 * v0;
        }
    }
    if tail_energy < 1e-4 {
        return 0xDEAD0003;
    }

    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        let err = verify_kat();
        if err != 0 {
            return err;
        }

        let mut flt = MoogLadderQuad::new(SAMPLE_RATE);
        let mut digest_buf = [0u8; 256];
        let mut acc_hash = 14695981039346656037u64;

        // 4 polyphonic bass/lead voices driven by band-limited sawtooth + sub-square waveforms
        // with swept cutoff and high analog resonance across 3 articulation passes.
        let base_freqs = [55.0f32, 82.41, 110.0, 146.83];

        for pass in 0..3 {
            flt.reset();
            let mut phases = [0.0f32; 4];
            let mut prev_x = f32x4_splat(0.0);
            let res_base = 0.55 + 0.14 * (pass as f32);

            for n in 0..BLOCK_LEN {
                // Modulate cutoff envelope every 32 samples
                if (n & 31) == 0 {
                    let t_norm = (n as f32) / (BLOCK_LEN as f32);
                    let lfo = 0.5 + 0.5 * libm::sinf(2.0 * core::f32::consts::PI * (2.0 + pass as f32) * t_norm);
                    let env = libm::expf(-3.2 * ((n % 1024) as f32) / 1024.0);
                    let fc = [
                        140.0 + 1800.0 * env + 300.0 * lfo,
                        220.0 + 2400.0 * env + 450.0 * lfo,
                        320.0 + 3200.0 * (1.0 - env) + 600.0 * lfo,
                        480.0 + 4200.0 * env,
                    ];
                    flt.set_params(fc, [res_base, res_base + 0.05, res_base + 0.08, res_base + 0.02], [1.6, 1.8, 2.0, 1.4]);
                }

                // PolyBLEP-lite detuned sawtooth + sub-oscillator across 4 voices
                let mut osc = [0.0f32; 4];
                for v in 0..4 {
                    let dt = (base_freqs[v] * (1.0 + 0.004 * (pass as f32))) / SAMPLE_RATE;
                    phases[v] += dt;
                    if phases[v] >= 1.0 {
                        phases[v] -= 1.0;
                    }
                    let saw = 2.0 * phases[v] - 1.0;
                    let sub = if phases[v] < 0.5 { 0.35 } else { -0.35 };
                    osc[v] = 0.65 * saw + 0.35 * sub;
                }

                let curr_x = f32x4(osc[0], osc[1], osc[2], osc[3]);
                let y = flt.process_quad(prev_x, curr_x);
                prev_x = curr_x;

                let packed = saturating_pcm16_pack(y);
                let slot = (n & 31) * 8;
                digest_buf[slot..slot + 8].copy_from_slice(&packed.to_le_bytes());

                if (n & 31) == 31 {
                    acc_hash ^= xxh3_64(&digest_buf);
                    acc_hash = acc_hash.wrapping_mul(1099511628211);
                }
            }
        }

        acc_hash
    }
}
