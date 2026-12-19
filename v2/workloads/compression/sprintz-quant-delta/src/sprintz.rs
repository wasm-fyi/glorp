use core::arch::wasm32::*;

pub const N_CHANNELS: usize = 8;
pub const N_STEPS: usize = 512;
pub const TOTAL_SAMPLES: usize = N_CHANNELS * N_STEPS;

#[inline(always)]
fn zigzag_encode_i16x8(v: v128) -> v128 {
    let shl = i16x8_shl(v, 1);
    let sign = i16x8_shr(v, 15);
    v128_xor(shl, sign)
}

#[inline(always)]
fn zigzag_decode_u16(z: u16) -> i16 {
    ((z >> 1) as i16) ^ (-((z & 1) as i16))
}

#[inline(always)]
fn horizontal_or_u16x8(v: v128) -> u16 {
    let s1 = v128_or(v, i32x4_shuffle::<2, 3, 0, 1>(v, v));
    let s2 = v128_or(s1, i16x8_shuffle::<2, 3, 0, 1, 6, 7, 4, 5>(s1, s1));
    let s3 = v128_or(s2, i16x8_shuffle::<1, 0, 3, 2, 5, 4, 7, 6>(s2, s2));
    u16x8_extract_lane::<0>(s3)
}

#[inline(always)]
fn pack_8x_u16_bits(vals: &[u16; 8], bw: usize, out: &mut [u8], pos: &mut usize) {
    if bw == 0 {
        return;
    }
    let mut acc: u64 = 0;
    let mut bits_in_acc: usize = 0;
    for &v in vals.iter() {
        acc |= (v as u64) << bits_in_acc;
        bits_in_acc += bw;
        while bits_in_acc >= 8 {
            out[*pos] = (acc & 0xFF) as u8;
            *pos += 1;
            acc >>= 8;
            bits_in_acc -= 8;
        }
    }
    if bits_in_acc > 0 {
        out[*pos] = (acc & 0xFF) as u8;
        *pos += 1;
    }
}

#[inline(always)]
fn unpack_8x_u16_bits(src: &[u8], pos: &mut usize, bw: usize, out: &mut [u16; 8]) {
    if bw == 0 {
        *out = [0u16; 8];
        return;
    }
    let mask = ((1u32 << bw) - 1) as u64;
    let mut acc: u64 = 0;
    let mut bits_in_acc: usize = 0;
    for slot in out.iter_mut() {
        while bits_in_acc < bw {
            acc |= (src[*pos] as u64) << bits_in_acc;
            *pos += 1;
            bits_in_acc += 8;
        }
        *slot = (acc & mask) as u16;
        acc >>= bw;
        bits_in_acc -= bw;
    }
}

/// Sprintz FIRE adaptive linear predictor + ZigZag + SIMD128 bit-width + zero-RLE encoder.
/// Returns (encoded_len, zero_blocks_count, nonzero_blocks_count).
pub fn sprintz_encode_simd(samples: &[i16; TOTAL_SAMPLES], out: &mut [u8]) -> (usize, u32, u32) {
    let mut prev = [0i16; N_CHANNELS];
    let mut prev2 = [0i16; N_CHANNELS];
    let mut alpha = [0i16; N_CHANNELS];

    let mut pos: usize = 0;
    let mut zero_run: u16 = 0;
    let mut zero_blocks: u32 = 0;
    let mut nonzero_blocks: u32 = 0;

    for t in 0..N_STEPS {
        let base = t * N_CHANNELS;
        let mut errs = [0i16; N_CHANNELS];

        // Online FIRE predictor update across the 8 sensor channels at timestep t
        for c in 0..N_CHANNELS {
            let x = samples[base + c];
            let delta = (prev[c] as i32) - (prev2[c] as i32);
            let pred_i32 = (prev[c] as i32) + (((alpha[c] as i32) * delta) >> 4);
            let pred = pred_i32 as i16;
            let err = x.wrapping_sub(pred);
            errs[c] = err;

            let grad = if err > 0 {
                1i16
            } else if err < 0 {
                -1
            } else {
                0
            };
            let d_sgn = if delta > 0 {
                1i16
            } else if delta < 0 {
                -1
            } else {
                0
            };
            let mut next_a = alpha[c] + grad * d_sgn;
            if next_a > 64 {
                next_a = 64;
            } else if next_a < -64 {
                next_a = -64;
            }
            alpha[c] = next_a;
            prev2[c] = prev[c];
            prev[c] = x;
        }

        // SIMD128 ZigZag map + horizontal OR for exact 8-sample block bit-width
        let v_err = unsafe { v128_load(errs.as_ptr() as *const v128) };
        let v_zz = zigzag_encode_i16x8(v_err);
        let max_or = horizontal_or_u16x8(v_zz);

        if max_or == 0 {
            zero_run += 1;
            zero_blocks += 1;
            if zero_run == 255 {
                out[pos] = 0; // bit_width = 0 => zero-RLE token
                out[pos + 1] = 255;
                pos += 2;
                zero_run = 0;
            }
        } else {
            if zero_run > 0 {
                out[pos] = 0;
                out[pos + 1] = zero_run as u8;
                pos += 2;
                zero_run = 0;
            }
            let bw = (16 - max_or.leading_zeros()) as usize;
            out[pos] = bw as u8;
            pos += 1;
            let mut zz_arr = [0u16; 8];
            unsafe {
                v128_store(zz_arr.as_mut_ptr() as *mut v128, v_zz);
            }
            pack_8x_u16_bits(&zz_arr, bw, out, &mut pos);
            nonzero_blocks += 1;
        }
    }

    if zero_run > 0 {
        out[pos] = 0;
        out[pos + 1] = zero_run as u8;
        pos += 2;
    }

    (pos, zero_blocks, nonzero_blocks)
}

pub fn sprintz_decode_simd(encoded: &[u8], out: &mut [i16; TOTAL_SAMPLES]) -> bool {
    let mut prev = [0i16; N_CHANNELS];
    let mut prev2 = [0i16; N_CHANNELS];
    let mut alpha = [0i16; N_CHANNELS];

    let mut pos: usize = 0;
    let mut t: usize = 0;

    while t < N_STEPS {
        if pos >= encoded.len() {
            return false;
        }
        let bw = encoded[pos] as usize;
        pos += 1;

        if bw == 0 {
            if pos >= encoded.len() {
                return false;
            }
            let run = encoded[pos] as usize;
            pos += 1;
            for _ in 0..run {
                if t >= N_STEPS {
                    return false;
                }
                let base = t * N_CHANNELS;
                for c in 0..N_CHANNELS {
                    let delta = (prev[c] as i32) - (prev2[c] as i32);
                    let pred = ((prev[c] as i32) + (((alpha[c] as i32) * delta) >> 4)) as i16;
                    out[base + c] = pred;
                    prev2[c] = prev[c];
                    prev[c] = pred;
                }
                t += 1;
            }
        } else {
            if bw > 16 || pos + bw > encoded.len() {
                return false;
            }
            let mut zz = [0u16; 8];
            unpack_8x_u16_bits(encoded, &mut pos, bw, &mut zz);
            let base = t * N_CHANNELS;
            for c in 0..N_CHANNELS {
                let err = zigzag_decode_u16(zz[c]);
                let delta = (prev[c] as i32) - (prev2[c] as i32);
                let pred = ((prev[c] as i32) + (((alpha[c] as i32) * delta) >> 4)) as i16;
                let x = pred.wrapping_add(err);
                out[base + c] = x;

                let grad = if err > 0 {
                    1i16
                } else if err < 0 {
                    -1
                } else {
                    0
                };
                let d_sgn = if delta > 0 {
                    1i16
                } else if delta < 0 {
                    -1
                } else {
                    0
                };
                let mut next_a = alpha[c] + grad * d_sgn;
                if next_a > 64 {
                    next_a = 64;
                } else if next_a < -64 {
                    next_a = -64;
                }
                alpha[c] = next_a;
                prev2[c] = prev[c];
                prev[c] = x;
            }
            t += 1;
        }
    }

    pos == encoded.len()
}
