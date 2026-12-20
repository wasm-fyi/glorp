#![no_std]

mod ms_matrix;

use core::panic::PanicInfo;
use libm::{cosf, fabsf, sinf};
use ms_matrix::{process_stereo_block, MsCorrelationMeter, MsMatrixParams};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

const SAMPLE_RATE: f32 = 48000.0;
const BLOCK_LEN: usize = 2048;
const TWO_PI: f32 = 6.283185307179586;

#[inline(always)]
fn fnv1a_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

fn fill_stereo_program(left: &mut [f32; BLOCK_LEN], right: &mut [f32; BLOCK_LEN], mode: usize) {
    let mut i = 0;
    while i < BLOCK_LEN {
        let t = (i as f32) / SAMPLE_RATE;
        let bass = 0.45 * sinf(TWO_PI * 95.0 * t);
        let lead_l = 0.30 * sinf(TWO_PI * 440.0 * t + 0.2);
        let lead_r = 0.30 * sinf(TWO_PI * 440.0 * t + 1.1);
        let air_l = 0.18 * cosf(TWO_PI * 2640.0 * t);
        let air_r = 0.18 * sinf(TWO_PI * 2640.0 * t);

        match mode & 3 {
            0 => {
                // Balanced pop mix
                left[i] = bass + lead_l + air_l;
                right[i] = bass + lead_r - air_r;
            }
            1 => {
                // Narrow/mono-heavy vocal mix
                left[i] = bass + 0.8 * lead_l + 0.1 * air_l;
                right[i] = bass + 0.8 * lead_l - 0.1 * air_r;
            }
            2 => {
                // Hard-panned stereo acoustic pair
                left[i] = 0.5 * bass + lead_l + 1.4 * air_l;
                right[i] = 0.5 * bass - 0.4 * lead_r + 1.4 * air_r;
            }
            _ => {
                // Partially out-of-phase wide pad (mono compatibility test)
                left[i] = 0.3 * bass + lead_l + air_l;
                right[i] = 0.3 * bass - 0.9 * lead_l - air_r;
            }
        }
        i += 1;
    }
}

fn verify_ms_properties() -> bool {
    let mut l = [0.0f32; 256];
    let mut r = [0.0f32; 256];
    let mut in_m = MsCorrelationMeter::new(15.0, SAMPLE_RATE);
    let mut out_m = MsCorrelationMeter::new(15.0, SAMPLE_RATE);

    // 1. Unity width (1.0) must be bit-accurate identity within float epsilon
    let mut i = 0;
    while i < 256 {
        let t = (i as f32) / SAMPLE_RATE;
        l[i] = 0.6 * sinf(TWO_PI * 300.0 * t);
        r[i] = 0.5 * cosf(TWO_PI * 520.0 * t);
        i += 1;
    }
    let l_orig = l;
    let r_orig = r;
    process_stereo_block(
        &mut l,
        &mut r,
        MsMatrixParams {
            width: 1.0,
            mid_gain_db: 0.0,
            side_gain_db: 0.0,
            pan: 0.0,
        },
        &mut in_m,
        &mut out_m,
    );
    i = 0;
    while i < 256 {
        if fabsf(l[i] - l_orig[i]) > 1e-5 || fabsf(r[i] - r_orig[i]) > 1e-5 {
            return false;
        }
        i += 1;
    }

    // 2. Width 0.0 collapses stereo to pure mono with correlation +1.0
    in_m.reset();
    out_m.reset();
    process_stereo_block(
        &mut l,
        &mut r,
        MsMatrixParams {
            width: 0.0,
            mid_gain_db: 0.0,
            side_gain_db: 0.0,
            pan: 0.0,
        },
        &mut in_m,
        &mut out_m,
    );
    if fabsf(out_m.correlation() - 1.0) > 1e-4 {
        return false;
    }

    // 3. Pure Side signal (L = -R) gives correlation -1.0
    in_m.reset();
    out_m.reset();
    i = 0;
    while i < 256 {
        let v = sinf(TWO_PI * 400.0 * (i as f32) / SAMPLE_RATE);
        l[i] = v;
        r[i] = -v;
        i += 1;
    }
    process_stereo_block(
        &mut l,
        &mut r,
        MsMatrixParams {
            width: 1.0,
            mid_gain_db: 0.0,
            side_gain_db: 0.0,
            pan: 0.0,
        },
        &mut in_m,
        &mut out_m,
    );
    if fabsf(out_m.correlation() + 1.0) > 1e-4 {
        return false;
    }

    true
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !verify_ms_properties() {
        return 0xDEAD_0005_0000_0001;
    }

    let mut left = [0.0f32; BLOCK_LEN];
    let mut right = [0.0f32; BLOCK_LEN];
    let mut in_meter = MsCorrelationMeter::new(40.0, SAMPLE_RATE);
    let mut out_meter = MsCorrelationMeter::new(40.0, SAMPLE_RATE);

    let presets = [
        MsMatrixParams { width: 0.0, mid_gain_db: 0.0, side_gain_db: -6.0, pan: 0.0 },
        MsMatrixParams { width: 0.65, mid_gain_db: 1.0, side_gain_db: -1.5, pan: -0.05 },
        MsMatrixParams { width: 1.0, mid_gain_db: 0.0, side_gain_db: 0.0, pan: 0.0 },
        MsMatrixParams { width: 1.45, mid_gain_db: -0.5, side_gain_db: 2.0, pan: 0.08 },
        MsMatrixParams { width: 1.85, mid_gain_db: -1.0, side_gain_db: 3.0, pan: 0.0 },
    ];

    let mut checksum: u64 = 14695981039346656037;
    let mut step = 0usize;
    while step < 12 {
        let params = presets[step % presets.len()];
        fill_stereo_program(&mut left, &mut right, step);
        in_meter.reset();
        out_meter.reset();
        process_stereo_block(&mut left, &mut right, params, &mut in_meter, &mut out_meter);

        let mut i = 0;
        while i < BLOCK_LEN {
            let ql = (left[i] * 8388607.0) as i32 as u32 as u64;
            let qr = (right[i] * 8388607.0) as i32 as u32 as u64;
            checksum = fnv1a_u64(checksum, ql ^ (qr << 32));
            i += 1;
        }

        let r_in = (in_meter.correlation() * 100000.0) as i32 as u32 as u64;
        let r_out = (out_meter.correlation() * 100000.0) as i32 as u32 as u64;
        let sm_db = (out_meter.side_to_mid_db() * 1000.0) as i32 as u32 as u64;
        let angle = (out_meter.goniometer_angle() * 100000.0) as i32 as u32 as u64;
        checksum = fnv1a_u64(checksum, r_in ^ (r_out << 32));
        checksum = fnv1a_u64(checksum, sm_db ^ (angle << 32));

        step += 1;
    }

    checksum
}
