use crate::otp::{hotp_compute, totp_compute, OtpAlgo};

pub fn verify_rfc4226_and_rfc6238() -> bool {
    let secret_20 = b"12345678901234567890";
    let secret_32 = b"12345678901234567890123456789012";
    let secret_64 = b"1234567890123456789012345678901234567890123456789012345678901234";

    // RFC 4226 Appendix D HOTP-SHA1 test values (6 digits, counters 0..9)
    const HOTP_EXPECTED: [u32; 10] = [
        755224, 287082, 359152, 969429, 338314,
        254676, 287922, 162583, 399871, 520489,
    ];
    let mut c = 0usize;
    while c < 10 {
        if hotp_compute(OtpAlgo::Sha1, secret_20, c as u64, 6) != HOTP_EXPECTED[c] {
            return false;
        }
        c += 1;
    }

    // RFC 6238 Appendix B TOTP test values (8 digits, X = 30s, T0 = 0)
    const TOTP_VECTORS: [(u64, u32, u32, u32); 6] = [
        (59, 94287082, 46119246, 90693936),
        (1111111109, 7081804, 68084774, 25091201),
        (1111111111, 14050471, 67062674, 99943326),
        (1234567890, 89005924, 91819424, 93441116),
        (2000000000, 69279037, 90698825, 38618901),
        (20000000000, 65353130, 77737706, 47863826),
    ];

    let mut idx = 0usize;
    while idx < TOTP_VECTORS.len() {
        let (ts, exp1, exp256, exp512) = TOTP_VECTORS[idx];
        if totp_compute(OtpAlgo::Sha1, secret_20, ts, 0, 30, 8) != exp1 {
            return false;
        }
        if totp_compute(OtpAlgo::Sha256, secret_32, ts, 0, 30, 8) != exp256 {
            return false;
        }
        if totp_compute(OtpAlgo::Sha512, secret_64, ts, 0, 30, 8) != exp512 {
            return false;
        }
        idx += 1;
    }

    true
}
