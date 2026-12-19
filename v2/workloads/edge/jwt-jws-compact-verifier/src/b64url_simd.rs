#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum B64Error {
    InvalidLength,
    InvalidChar,
    NonZeroPaddingBits,
}

#[inline]
fn decode_sextet_scalar(b: u8) -> Result<u8, B64Error> {
    match b {
        b'A'..=b'Z' => Ok(b - b'A'),
        b'a'..=b'z' => Ok(b - b'a' + 26),
        b'0'..=b'9' => Ok(b - b'0' + 52),
        b'-' => Ok(62),
        b'_' => Ok(63),
        _ => Err(B64Error::InvalidChar),
    }
}

/// Decodes unpadded RFC 4648 §5 Base64URL bytes using Wasm SIMD128 (16 input bytes -> 12 output bytes).
pub fn decode_base64url_simd(input: &[u8]) -> Result<Vec<u8>, B64Error> {
    let n = input.len();
    let rem = n & 3;
    if rem == 1 {
        return Err(B64Error::InvalidLength);
    }
    let out_len = (n >> 2) * 3 + match rem {
        0 => 0,
        2 => 1,
        3 => 2,
        _ => unreachable!(),
    };
    let mut out = vec![0u8; out_len];
    let mut in_pos = 0usize;
    let mut out_pos = 0usize;

    #[cfg(target_arch = "wasm32")]
    unsafe {
        let c_upper_lo = u8x16_splat(b'A');
        let c_upper_hi = u8x16_splat(b'Z');
        let c_lower_lo = u8x16_splat(b'a');
        let c_lower_hi = u8x16_splat(b'z');
        let c_digit_lo = u8x16_splat(b'0');
        let c_digit_hi = u8x16_splat(b'9');
        let c_dash = u8x16_splat(b'-');
        let c_under = u8x16_splat(b'_');

        let off_upper = u8x16_splat(0u8.wrapping_sub(b'A'));
        let off_lower = u8x16_splat(26u8.wrapping_sub(b'a'));
        let off_digit = u8x16_splat(52u8.wrapping_sub(b'0'));
        let val_dash = u8x16_splat(62);
        let val_under = u8x16_splat(63);

        let m_s0 = u32x4_splat(0x0000_003F);
        let m_b0_hi = u32x4_splat(0x0000_0003);
        let m_s1_lo = u32x4_splat(0x0000_0F00);
        let m_b1_lo = u32x4_splat(0x0000_0F00);
        let m_s2_lo = u32x4_splat(0x0003_0000);
        let m_s3 = u32x4_splat(0x003F_0000);

        // Process 16 input bytes -> 12 output bytes, keeping 4 bytes headroom for 16-byte store
        while in_pos + 16 <= n && out_pos + 16 <= out_len {
            let v = v128_load(input.as_ptr().add(in_pos) as *const v128);

            let is_upper = v128_and(u8x16_ge(v, c_upper_lo), u8x16_le(v, c_upper_hi));
            let is_lower = v128_and(u8x16_ge(v, c_lower_lo), u8x16_le(v, c_lower_hi));
            let is_digit = v128_and(u8x16_ge(v, c_digit_lo), u8x16_le(v, c_digit_hi));
            let is_dash = i8x16_eq(v, c_dash);
            let is_under = i8x16_eq(v, c_under);

            let valid = v128_or(
                v128_or(is_upper, is_lower),
                v128_or(is_digit, v128_or(is_dash, is_under)),
            );
            if !u8x16_all_true(valid) {
                return Err(B64Error::InvalidChar);
            }

            let mut sextets = u8x16_splat(0);
            sextets = v128_bitselect(i8x16_add(v, off_upper), sextets, is_upper);
            sextets = v128_bitselect(i8x16_add(v, off_lower), sextets, is_lower);
            sextets = v128_bitselect(i8x16_add(v, off_digit), sextets, is_digit);
            sextets = v128_bitselect(val_dash, sextets, is_dash);
            sextets = v128_bitselect(val_under, sextets, is_under);

            let t0 = u32x4_shl(v128_and(sextets, m_s0), 2);
            let t1 = v128_and(u32x4_shr(sextets, 12), m_b0_hi);
            let t2 = u32x4_shl(v128_and(sextets, m_s1_lo), 4);
            let t3 = v128_and(u32x4_shr(sextets, 10), m_b1_lo);
            let t4 = u32x4_shl(v128_and(sextets, m_s2_lo), 6);
            let t5 = v128_and(u32x4_shr(sextets, 8), m_s3);

            let packed = v128_or(v128_or(t0, t1), v128_or(v128_or(t2, t3), v128_or(t4, t5)));
            let compacted = i8x16_shuffle::<
                0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 3, 7, 11, 15,
            >(packed, packed);

            v128_store(out.as_mut_ptr().add(out_pos) as *mut v128, compacted);
            in_pos += 16;
            out_pos += 12;
        }
    }

    // Scalar loop for remaining full 4-char blocks
    while in_pos + 4 <= n {
        let s0 = decode_sextet_scalar(input[in_pos])?;
        let s1 = decode_sextet_scalar(input[in_pos + 1])?;
        let s2 = decode_sextet_scalar(input[in_pos + 2])?;
        let s3 = decode_sextet_scalar(input[in_pos + 3])?;
        out[out_pos] = (s0 << 2) | (s1 >> 4);
        out[out_pos + 1] = ((s1 & 0x0F) << 4) | (s2 >> 2);
        out[out_pos + 2] = ((s2 & 0x03) << 6) | s3;
        in_pos += 4;
        out_pos += 3;
    }

    // Final 2 or 3 unpadded chars with strict canonical zero-bit check
    if rem == 2 {
        let s0 = decode_sextet_scalar(input[in_pos])?;
        let s1 = decode_sextet_scalar(input[in_pos + 1])?;
        if (s1 & 0x0F) != 0 {
            return Err(B64Error::NonZeroPaddingBits);
        }
        out[out_pos] = (s0 << 2) | (s1 >> 4);
    } else if rem == 3 {
        let s0 = decode_sextet_scalar(input[in_pos])?;
        let s1 = decode_sextet_scalar(input[in_pos + 1])?;
        let s2 = decode_sextet_scalar(input[in_pos + 2])?;
        if (s2 & 0x03) != 0 {
            return Err(B64Error::NonZeroPaddingBits);
        }
        out[out_pos] = (s0 << 2) | (s1 >> 4);
        out[out_pos + 1] = ((s1 & 0x0F) << 4) | (s2 >> 2);
    }

    Ok(out)
}

const B64URL_ALPHABET: &[u8; 64] =
    b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

pub fn encode_base64url(data: &[u8]) -> String {
    let mut out = Vec::with_capacity((data.len() * 4 + 2) / 3);
    let mut i = 0usize;
    while i + 3 <= data.len() {
        let b0 = data[i];
        let b1 = data[i + 1];
        let b2 = data[i + 2];
        out.push(B64URL_ALPHABET[(b0 >> 2) as usize]);
        out.push(B64URL_ALPHABET[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize]);
        out.push(B64URL_ALPHABET[(((b1 & 0x0F) << 2) | (b2 >> 6)) as usize]);
        out.push(B64URL_ALPHABET[(b2 & 0x3F) as usize]);
        i += 3;
    }
    let rem = data.len() - i;
    if rem == 1 {
        let b0 = data[i];
        out.push(B64URL_ALPHABET[(b0 >> 2) as usize]);
        out.push(B64URL_ALPHABET[((b0 & 0x03) << 4) as usize]);
    } else if rem == 2 {
        let b0 = data[i];
        let b1 = data[i + 1];
        out.push(B64URL_ALPHABET[(b0 >> 2) as usize]);
        out.push(B64URL_ALPHABET[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize]);
        out.push(B64URL_ALPHABET[((b1 & 0x0F) << 2) as usize]);
    }
    String::from_utf8(out).unwrap()
}
