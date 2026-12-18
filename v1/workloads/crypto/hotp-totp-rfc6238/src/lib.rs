#![no_std]

mod otp;
mod vectors;

use core::panic::PanicInfo;
use otp::{hotp_compute, totp_compute, verify_hotp_resync, verify_totp_window, OtpAlgo};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[inline(always)]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fill_bytes(buf: &mut [u8], rng: &mut u64) {
    let mut w = 0u64;
    let mut i = 0usize;
    while i < buf.len() {
        if (i & 7) == 0 {
            w = splitmix64(rng);
        }
        buf[i] = (w & 0xff) as u8;
        w >>= 8;
        i += 1;
    }
}

#[inline(always)]
fn fnv1a_u64(mut h: u64, val: u64) -> u64 {
    h ^= val;
    h.wrapping_mul(1099511628211)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    if !vectors::verify_rfc4226_and_rfc6238() {
        return 0xDEAD_6238_0000_0001;
    }

    let mut rng: u64 = 0x4226_6238_0790_2026;
    let mut hash: u64 = 14695981039346656037;
    let mut checks: u64 = 0;

    let mut secret = [0u8; 32];
    let algos = [OtpAlgo::Sha1, OtpAlgo::Sha256, OtpAlgo::Sha512];

    // Simulate 16 multi-algorithm OTP accounts
    let mut acct = 0usize;
    while acct < 16 {
        let algo = algos[acct % 3];
        let sec_len = match algo {
            OtpAlgo::Sha1 => 20,
            OtpAlgo::Sha256 => 32,
            OtpAlgo::Sha512 => 32,
        };
        fill_bytes(&mut secret[..sec_len], &mut rng);
        let digits = if (acct & 1) == 0 { 6 } else { 8 };

        // HOTP counter progression + look-ahead resync verification
        let mut counter = (acct as u64) * 100 + 7;
        let mut step = 0u64;
        while step < 6 {
            let drift = step & 1; // simulate 0 or 1 skipped button press
            let code = hotp_compute(algo, &secret[..sec_len], counter + drift, digits);
            match verify_hotp_resync(algo, &secret[..sec_len], counter, 3, digits, code) {
                Some(next_c) if next_c == counter + drift + 1 => {
                    counter = next_c;
                    checks += 1;
                }
                _ => return 0xDEAD_6238_0000_0002,
            }
            hash = fnv1a_u64(hash, code as u64);

            // Reject stale/tampered code
            let bad_code = (code + 1) % if digits == 6 { 1_000_000 } else { 100_000_000 };
            if verify_hotp_resync(algo, &secret[..sec_len], counter, 2, digits, bad_code).is_some() {
                return 0xDEAD_6238_0000_0003;
            }
            step += 1;
        }

        // TOTP 30-second window verification with clock skew & replay protection
        let base_time = 1_700_000_000u64 + (acct as u64) * 900;
        let mut last_step: Option<u64> = None;
        let mut t_idx = 0u64;
        while t_idx < 6 {
            let server_time = base_time + t_idx * 30;
            // Client clock skewed by -30s, 0s, or +30s
            let skew_sec: i64 = match t_idx % 3 {
                0 => -30,
                1 => 0,
                _ => 30,
            };
            let client_time = (server_time as i64 + skew_sec) as u64;
            let token = totp_compute(algo, &secret[..sec_len], client_time, 0, 30, digits);

            // Ensure strictly advancing step wrt last_step
            let candidate_step = client_time / 30;
            if last_step.map_or(true, |prev| candidate_step > prev) {
                match verify_totp_window(
                    algo,
                    &secret[..sec_len],
                    server_time,
                    0,
                    30,
                    digits,
                    1,
                    last_step,
                    token,
                ) {
                    Some(accepted) => {
                        // Replay of the exact same token at the same window must fail
                        if verify_totp_window(
                            algo,
                            &secret[..sec_len],
                            server_time,
                            0,
                            30,
                            digits,
                            1,
                            Some(accepted),
                            token,
                        ).is_some()
                        {
                            return 0xDEAD_6238_0000_0004;
                        }
                        last_step = Some(accepted);
                        checks += 1;
                    }
                    None => return 0xDEAD_6238_0000_0005,
                }
            }
            hash = fnv1a_u64(hash, token as u64);
            t_idx += 1;
        }

        acct += 1;
    }

    hash ^ (checks << 32)
}
