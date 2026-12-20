#![no_std]

extern crate alloc;

mod alloc_bump;
mod factorize;
mod gf_field;
mod gf_poly;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use factorize::{factorize_gf_poly, rabin_is_irreducible};
use gf_field::PrimeField;
use gf_poly::GfPoly;
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_and_hash_case(
    f: PrimeField,
    poly: &GfPoly,
    seed: u64,
    hasher: &mut Xxh64,
) -> Result<(), u64> {
    let target = poly.monic(f);
    let factors = factorize_gf_poly(f, &target, seed);
    if factors.is_empty() {
        return Err(0xDEAD_0001);
    }

    let mut reconstructed = GfPoly::one();
    for fac in &factors {
        if !rabin_is_irreducible(f, &fac.poly) {
            return Err(0xDEAD_0002);
        }
        for _ in 0..fac.mult {
            reconstructed = reconstructed.mul(f, &fac.poly);
        }
        hasher.update(&(fac.mult as u64).to_le_bytes());
        hasher.update(&(fac.poly.coeffs.len() as u64).to_le_bytes());
        for &c in &fac.poly.coeffs {
            hasher.update(&c.to_le_bytes());
        }
    }

    if reconstructed != target {
        return Err(0xDEAD_0003);
    }
    hasher.update(&(factors.len() as u64).to_le_bytes());
    Ok(())
}

fn pseudo_poly(f: PrimeField, deg: usize, mut seed: u64) -> GfPoly {
    let mut coeffs = Vec::with_capacity(deg + 1);
    for i in 0..deg {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let c = ((seed >> 17) ^ (i as u64).wrapping_mul(0x9e37)) % f.p;
        coeffs.push(c);
    }
    coeffs.push(1);
    GfPoly::from_slice(f, &coeffs)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();
    let mut hasher = Xxh64::new(0x2026_1218_cafe_babe);

    // 1. GF(2): x^63 - 1 (splits into all irreducible factors of degrees dividing 6)
    {
        let f2 = PrimeField::new(2);
        let mut c63 = alloc::vec![0u64; 64];
        c63[0] = 1;
        c63[63] = 1;
        let p63 = GfPoly::from_slice(f2, &c63);
        if let Err(e) = verify_and_hash_case(f2, &p63, 0x1001, &mut hasher) {
            return e;
        }

        // Characteristic-2 repeated factors including p-th powers:
        // (x^5 + x^2 + 1)^2 * (x^4 + x + 1)^3 * (x^6 + x + 1) * (x^3 + x + 1)^4
        let a = GfPoly::from_slice(f2, &[1, 0, 1, 0, 0, 1]);
        let b = GfPoly::from_slice(f2, &[1, 1, 0, 0, 1]);
        let c = GfPoly::from_slice(f2, &[1, 1, 0, 0, 0, 0, 1]);
        let d = GfPoly::from_slice(f2, &[1, 1, 0, 1]);
        let mut prod = a.mul(f2, &a);
        prod = prod.mul(f2, &b).mul(f2, &b).mul(f2, &b);
        prod = prod.mul(f2, &c);
        for _ in 0..4 {
            prod = prod.mul(f2, &d);
        }
        if let Err(e) = verify_and_hash_case(f2, &prod, 0x1002, &mut hasher) {
            return e;
        }
    }

    // 2. GF(3): degree-35 product including Frobenius 3rd-power multiplicity
    {
        let f3 = PrimeField::new(3);
        let p1 = GfPoly::from_slice(f3, &[1, 0, 1]); // x^2 + 1 (irreducible mod 3)
        let p2 = GfPoly::from_slice(f3, &[1, 2, 0, 1]); // x^3 + 2x + 1
        let p3 = pseudo_poly(f3, 14, 0x3333);
        let mut poly = p1.mul(f3, &p1).mul(f3, &p1); // (x^2 + 1)^3 -> zero derivative branch!
        poly = poly.mul(f3, &p2).mul(f3, &p2);
        poly = poly.mul(f3, &p3);
        if let Err(e) = verify_and_hash_case(f3, &poly, 0x2001, &mut hasher) {
            return e;
        }
    }

    // 3. GF(17): dense degree-36 polynomial + x^16 - 1
    {
        let f17 = PrimeField::new(17);
        let p1 = pseudo_poly(f17, 20, 0x1701);
        let p2 = pseudo_poly(f17, 16, 0x1702);
        let poly = p1.mul(f17, &p2);
        if let Err(e) = verify_and_hash_case(f17, &poly, 0x3001, &mut hasher) {
            return e;
        }
    }

    // 4. GF(257): Fermat prime degree-30 dense polynomial
    {
        let f257 = PrimeField::new(257);
        let poly = pseudo_poly(f257, 30, 0x257a_bcde);
        if let Err(e) = verify_and_hash_case(f257, &poly, 0x4001, &mut hasher) {
            return e;
        }
    }

    // 5. GF(65537): degree-26 dense polynomial with squared subfactor
    {
        let f65537 = PrimeField::new(65537);
        let sq = pseudo_poly(f65537, 5, 0x65537);
        let rest = pseudo_poly(f65537, 16, 0x998877);
        let poly = sq.mul(f65537, &sq).mul(f65537, &rest);
        if let Err(e) = verify_and_hash_case(f65537, &poly, 0x5001, &mut hasher) {
            return e;
        }
    }

    // 6. GF(1_000_000_007): 30-bit prime degree-24 dense polynomial
    {
        let fp = PrimeField::new(1_000_000_007);
        let poly = pseudo_poly(fp, 24, 0x1000_0007);
        if let Err(e) = verify_and_hash_case(fp, &poly, 0x6001, &mut hasher) {
            return e;
        }
    }

    // 7. GF(2^61 - 1): 61-bit Mersenne prime degree-18 polynomial
    {
        let mersenne61 = PrimeField::new((1u64 << 61) - 1);
        let poly = pseudo_poly(mersenne61, 18, 0x6161_6161_6161);
        if let Err(e) = verify_and_hash_case(mersenne61, &poly, 0x7001, &mut hasher) {
            return e;
        }
    }

    hasher.digest()
}
