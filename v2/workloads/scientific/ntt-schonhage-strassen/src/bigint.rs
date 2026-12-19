use core::arch::wasm32::*;

use crate::crt::crt_reconstruct_and_carry;
use crate::ntt::{ntt_transform, pointwise_mul, Goldilocks, SolinasP2};

/// Zero-extends 32-bit limbs into a zero-padded 64-bit NTT buffer using SIMD128 unpack.
pub fn pack_u32_to_u64_ntt(limbs: &[u32], buf: &mut [u64]) {
    buf.fill(0);
    let mut i = 0usize;
    while i + 3 < limbs.len() {
        unsafe {
            let v = v128_load(limbs.as_ptr().add(i) as *const v128);
            let zero = u32x4_splat(0);
            let lo = i32x4_shuffle::<0, 4, 1, 5>(v, zero);
            let hi = i32x4_shuffle::<2, 6, 3, 7>(v, zero);
            v128_store(buf.as_mut_ptr().add(i) as *mut v128, lo);
            v128_store(buf.as_mut_ptr().add(i + 2) as *mut v128, hi);
        }
        i += 4;
    }
    while i < limbs.len() {
        buf[i] = limbs[i] as u64;
        i += 1;
    }
}

/// Exact O(n log n) multiplication of arbitrary-size 32-bit limb integers
/// via dual 64-bit NTT rings (Goldilocks + SolinasP2) and Garner CRT reconstruction.
pub fn ntt_multiply_limbs(a: &[u32], b: &[u32]) -> Vec<u32> {
    if a.is_empty() || b.is_empty() || (a.len() == 1 && a[0] == 0) || (b.len() == 1 && b[0] == 0) {
        return vec![0];
    }

    let prod_len = a.len() + b.len();
    let ntt_len = prod_len.next_power_of_two().max(4);

    let mut a1 = vec![0u64; ntt_len];
    let mut b1 = vec![0u64; ntt_len];
    let mut a2 = vec![0u64; ntt_len];
    let mut b2 = vec![0u64; ntt_len];

    pack_u32_to_u64_ntt(a, &mut a1);
    pack_u32_to_u64_ntt(b, &mut b1);
    a2.copy_from_slice(&a1);
    b2.copy_from_slice(&b1);

    ntt_transform::<Goldilocks>(&mut a1, false);
    ntt_transform::<Goldilocks>(&mut b1, false);
    pointwise_mul::<Goldilocks>(&mut a1, &b1);
    ntt_transform::<Goldilocks>(&mut a1, true);

    ntt_transform::<SolinasP2>(&mut a2, false);
    ntt_transform::<SolinasP2>(&mut b2, false);
    pointwise_mul::<SolinasP2>(&mut a2, &b2);
    ntt_transform::<SolinasP2>(&mut a2, true);

    crt_reconstruct_and_carry(&a1, &a2, prod_len)
}

pub fn add_limbs(a: &[u32], b: &[u32]) -> Vec<u32> {
    let n = a.len().max(b.len());
    let mut out = Vec::with_capacity(n + 1);
    let mut carry = 0u64;
    for i in 0..n {
        let av = if i < a.len() { a[i] as u64 } else { 0 };
        let bv = if i < b.len() { b[i] as u64 } else { 0 };
        let s = av + bv + carry;
        out.push(s as u32);
        carry = s >> 32;
    }
    if carry > 0 {
        out.push(carry as u32);
    }
    while out.len() > 1 && *out.last().unwrap() == 0 {
        out.pop();
    }
    out
}

pub fn sub_limbs(a: &[u32], b: &[u32]) -> Vec<u32> {
    // Assumes a >= b
    let mut out = Vec::with_capacity(a.len());
    let mut borrow = 0i64;
    for i in 0..a.len() {
        let av = a[i] as i64;
        let bv = if i < b.len() { b[i] as i64 } else { 0 };
        let mut d = av - bv - borrow;
        if d < 0 {
            d += 1i64 << 32;
            borrow = 1;
        } else {
            borrow = 0;
        }
        out.push(d as u32);
    }
    while out.len() > 1 && *out.last().unwrap() == 0 {
        out.pop();
    }
    out
}
