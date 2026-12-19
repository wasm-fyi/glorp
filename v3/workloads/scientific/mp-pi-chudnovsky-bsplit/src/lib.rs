mod chudnovsky;
mod simd_digits;
mod verify_pi;

use chudnovsky::compute_pi_chudnovsky;
use simd_digits::simd_digest_digits;
use verify_pi::{bbp_hex_digit, compute_pi_machin_takano};
use xxhash_rust::xxh64::xxh64;

const PI_PREFIX_100: &[u8] =
    b"31415926535897932384626433832795028841971693993751058209749445923078164062862089986280348253421170679";

#[inline]
fn mix64(h: u64, x: u64) -> u64 {
    let mut z = h ^ x;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc = 0xcbf2_9ce4_8422_2325u64;

    // 1. Cross-verify Chudnovsky (500 digits) against independent Takano-Machin arctan series
    let pi_chud_500 = compute_pi_chudnovsky(500);
    let pi_mach_500 = compute_pi_machin_takano(500);
    assert_eq!(pi_chud_500, pi_mach_500);

    // 2. Spot-check BBP hexadecimal digits of pi (pi = 3.243F6A8885A308D3... in hex)
    let expected_hex: [u8; 16] = [
        0x2, 0x4, 0x3, 0xF, 0x6, 0xA, 0x8, 0x8,
        0x8, 0x5, 0xA, 0x3, 0x0, 0x8, 0xD, 0x3,
    ];
    for (pos, &exp_h) in expected_hex.iter().enumerate() {
        let got = bbp_hex_digit(pos);
        assert_eq!(got, exp_h);
        acc = mix64(acc, got as u64);
    }
    // Also probe deeper BBP hex digits (positions 64, 128, 256)
    for &pos in &[64usize, 128, 256] {
        acc = mix64(acc, bbp_hex_digit(pos) as u64);
    }

    // 3. Multi-precision Chudnovsky binary-splitting runs at 1000, 2500, and 5000 decimal digits
    for &digits in &[1000usize, 2500, 5000] {
        let pi_scaled = compute_pi_chudnovsky(digits);
        let ascii = pi_scaled.to_str_radix(10);
        let bytes = ascii.as_bytes();
        assert_eq!(bytes.len(), digits + 1);
        assert_eq!(&bytes[..PI_PREFIX_100.len()], PI_PREFIX_100);

        let (dot_sum, hist) = simd_digest_digits(bytes);
        acc = mix64(acc, dot_sum);
        for &c in &hist {
            acc = mix64(acc, c as u64);
        }
        acc = mix64(acc, xxh64(bytes, acc));
    }

    acc
}
