#![no_std]

mod sprintz;

use core::panic::PanicInfo;
use core::ptr::addr_of_mut;
use crc32fast::Hasher;
use sprintz::{sprintz_decode_simd, sprintz_encode_simd, N_CHANNELS, N_STEPS, TOTAL_SAMPLES};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

static mut BUF_IN: [i16; TOTAL_SAMPLES] = [0; TOTAL_SAMPLES];
static mut BUF_ENC: [u8; TOTAL_SAMPLES * 2 + 1024] = [0; TOTAL_SAMPLES * 2 + 1024];
static mut BUF_DEC: [i16; TOTAL_SAMPLES] = [0; TOTAL_SAMPLES];

fn generate_sensor_stream(samples: &mut [i16; TOTAL_SAMPLES], variant: usize) {
    let mut rng: u32 = 0x13579BDFu32 ^ (variant as u32 * 0x9E3779B9);
    for t in 0..N_STEPS {
        let base = t * N_CHANNELS;
        for c in 0..N_CHANNELS {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            let val: i32 = match variant {
                0 => {
                    // Piecewise constant / linear ramp (triggers frequent zero-RLE blocks)
                    let seg = t / 64;
                    if seg % 2 == 0 {
                        ((seg * 120 + c * 35) as i32) + ((t as i32) * ((c as i32) - 3))
                    } else {
                        (seg * 120 + c * 35) as i32
                    }
                }
                1 => {
                    // Triangle/sawtooth IMU motion + small quantization jitter
                    let phase = ((t * (c + 1)) % 64) as i32;
                    let tri = if phase < 32 { phase * 18 } else { (64 - phase) * 18 };
                    tri + ((rng & 7) as i32) - 3
                }
                _ => {
                    // Multi-rate pressure/temperature drift + periodic spikes
                    let drift = ((t as i32) * (c as i32 + 2)) >> 1;
                    let spike = if (t % 97) == 0 { ((rng & 511) as i32) - 256 } else { 0 };
                    drift + spike + ((rng & 3) as i32)
                }
            };
            samples[base + c] = val as i16;
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h: u64 = 14695981039346656037u64;

    unsafe {
        let inp = &mut *addr_of_mut!(BUF_IN);
        let enc = &mut *addr_of_mut!(BUF_ENC);
        let dec = &mut *addr_of_mut!(BUF_DEC);

        for variant in 0..3 {
            generate_sensor_stream(inp, variant);
            let (enc_len, z_blocks, nz_blocks) = sprintz_encode_simd(inp, enc);

            let mut crc = Hasher::new();
            crc.update(&enc[..enc_len]);
            let crc_val = crc.finalize();

            h = (h ^ enc_len as u64).wrapping_mul(1099511628211u64);
            h = (h ^ z_blocks as u64).wrapping_mul(1099511628211u64);
            h = (h ^ nz_blocks as u64).wrapping_mul(1099511628211u64);
            h = (h ^ crc_val as u64).wrapping_mul(1099511628211u64);

            if !sprintz_decode_simd(&enc[..enc_len], dec) {
                return 0xDEAD0001;
            }
            for i in 0..TOTAL_SAMPLES {
                if inp[i] != dec[i] {
                    return 0xDEAD0002;
                }
                h = (h ^ (dec[i] as u16 as u64)).wrapping_mul(1099511628211u64);
            }
        }
    }

    h
}
