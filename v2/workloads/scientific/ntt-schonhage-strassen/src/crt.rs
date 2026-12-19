use crate::ntt::{NttPrime, SolinasP2, P1, P2};

/// Precomputed P1^{-1} mod P2
const INV_P1_MOD_P2: u64 = 18446744055098026669;

/// Exact Garner CRT reconstruction for x in [0, P1*P2) from residues (r1 mod P1, r2 mod P2).
#[inline(always)]
pub fn garner_crt_u128(r1: u64, r2: u64) -> u128 {
    let r1_mod_p2 = if r1 >= P2 { r1 - P2 } else { r1 };
    let diff = SolinasP2::sub(r2, r1_mod_p2);
    let k = SolinasP2::mul(diff, INV_P1_MOD_P2);
    (r1 as u128) + (k as u128) * (P1 as u128)
}

/// Reconstruct 32-bit limb product from dual-prime NTT convolution outputs (r1_buf, r2_buf)
/// with full carry propagation.
pub fn crt_reconstruct_and_carry(r1_buf: &[u64], r2_buf: &[u64], out_len: usize) -> Vec<u32> {
    let mut out = vec![0u32; out_len];
    let mut carry: u128 = 0;

    for i in 0..out_len {
        let coeff = garner_crt_u128(r1_buf[i], r2_buf[i]);
        let total = coeff + carry;
        out[i] = (total & 0xFFFF_FFFF) as u32;
        carry = total >> 32;
    }

    while carry > 0 {
        out.push((carry & 0xFFFF_FFFF) as u32);
        carry >>= 32;
    }
    while out.len() > 1 && *out.last().unwrap() == 0 {
        out.pop();
    }
    out
}
