use hmac::{Hmac, Mac};
use sha1::Sha1;
use sha2::{Sha256, Sha512};
use subtle::ConstantTimeEq;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum OtpAlgo {
    Sha1,
    Sha256,
    Sha512,
}

#[inline(always)]
fn pow10(digits: u32) -> u32 {
    let mut p = 1u32;
    let mut i = 0u32;
    while i < digits {
        p *= 10;
        i += 1;
    }
    p
}

/// RFC 4226 Section 5.3 dynamic truncation on an arbitrary HMAC digest buffer.
pub fn dynamic_truncate(digest: &[u8], digits: u32) -> u32 {
    let offset = (digest[digest.len() - 1] & 0x0f) as usize;
    let bin_code: u32 = (((digest[offset] & 0x7f) as u32) << 24)
        | ((digest[offset + 1] as u32) << 16)
        | ((digest[offset + 2] as u32) << 8)
        | (digest[offset + 3] as u32);
    bin_code % pow10(digits)
}

pub fn hotp_compute(algo: OtpAlgo, secret: &[u8], counter: u64, digits: u32) -> u32 {
    let msg = counter.to_be_bytes();
    match algo {
        OtpAlgo::Sha1 => {
            let mut mac = <Hmac<Sha1>>::new_from_slice(secret).expect("valid key");
            mac.update(&msg);
            let tag = mac.finalize().into_bytes();
            dynamic_truncate(&tag, digits)
        }
        OtpAlgo::Sha256 => {
            let mut mac = <Hmac<Sha256>>::new_from_slice(secret).expect("valid key");
            mac.update(&msg);
            let tag = mac.finalize().into_bytes();
            dynamic_truncate(&tag, digits)
        }
        OtpAlgo::Sha512 => {
            let mut mac = <Hmac<Sha512>>::new_from_slice(secret).expect("valid key");
            mac.update(&msg);
            let tag = mac.finalize().into_bytes();
            dynamic_truncate(&tag, digits)
        }
    }
}

pub fn totp_step(unix_time: u64, t0: u64, period: u64) -> u64 {
    (unix_time.saturating_sub(t0)) / period
}

pub fn totp_compute(
    algo: OtpAlgo,
    secret: &[u8],
    unix_time: u64,
    t0: u64,
    period: u64,
    digits: u32,
) -> u32 {
    let step = totp_step(unix_time, t0, period);
    hotp_compute(algo, secret, step, digits)
}

/// Constant-time 32-bit OTP comparison.
#[inline(always)]
fn ct_eq_code(a: u32, b: u32) -> bool {
    a.to_le_bytes().ct_eq(&b.to_le_bytes()).into()
}

/// Verify HOTP within look-ahead window `[counter, counter + look_ahead]`.
/// Returns `Some(next_counter)` on match (preventing replay), `None` otherwise.
pub fn verify_hotp_resync(
    algo: OtpAlgo,
    secret: &[u8],
    counter: u64,
    look_ahead: u64,
    digits: u32,
    candidate_code: u32,
) -> Option<u64> {
    let mut matched: Option<u64> = None;
    let mut offset = 0u64;
    while offset <= look_ahead {
        let c = counter + offset;
        let expected = hotp_compute(algo, secret, c, digits);
        if ct_eq_code(expected, candidate_code) && matched.is_none() {
            matched = Some(c + 1);
        }
        offset += 1;
    }
    matched
}

/// Verify TOTP within `[-skew_steps, +skew_steps]` around the current 30s window,
/// rejecting steps `<= last_accepted_step` (replay protection).
pub fn verify_totp_window(
    algo: OtpAlgo,
    secret: &[u8],
    unix_time: u64,
    t0: u64,
    period: u64,
    digits: u32,
    skew_steps: u64,
    last_accepted_step: Option<u64>,
    candidate_code: u32,
) -> Option<u64> {
    let center = totp_step(unix_time, t0, period);
    let start = center.saturating_sub(skew_steps);
    let end = center + skew_steps;
    let mut matched: Option<u64> = None;
    let mut step = start;
    while step <= end {
        let replay_ok = match last_accepted_step {
            Some(prev) => step > prev,
            None => true,
        };
        let expected = hotp_compute(algo, secret, step, digits);
        if replay_ok && ct_eq_code(expected, candidate_code) && matched.is_none() {
            matched = Some(step);
        }
        step += 1;
    }
    matched
}
