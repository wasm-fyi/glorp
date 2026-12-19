use alloc::vec::Vec;
use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{RngCore, SeedableRng};

use crate::gf_field::PrimeField;
use crate::gf_poly::GfPoly;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Factor {
    pub poly: GfPoly,
    pub mult: u32,
}

/// Yun's squarefree factorization over GF(p), including characteristic-p p-th root recursion.
pub fn squarefree_factorize(f: PrimeField, poly: &GfPoly) -> Vec<Factor> {
    let mut result: Vec<Factor> = Vec::new();
    let mut curr = poly.monic(f);
    let mut mult_scale: u32 = 1;

    while curr.deg() > 0 {
        let deriv = curr.derivative(f);
        if deriv.is_zero() {
            curr = curr.pth_root(f);
            mult_scale *= f.p as u32;
            continue;
        }
        let mut c = GfPoly::gcd(f, &curr, &deriv);
        let mut w = curr.div_rem(f, &c).0;
        let mut i: u32 = 1;
        while w.deg() > 0 {
            let y = GfPoly::gcd(f, &w, &c);
            let z = w.div_rem(f, &y).0;
            if z.deg() > 0 {
                result.push(Factor {
                    poly: z.monic(f),
                    mult: i * mult_scale,
                });
            }
            w = y;
            c = c.div_rem(f, &w).0;
            i += 1;
        }
        if c.deg() > 0 {
            curr = c.pth_root(f);
            mult_scale *= f.p as u32;
        } else {
            break;
        }
    }

    result
}

/// Distinct-Degree Factorization (DDF) of a squarefree monic polynomial over GF(p).
/// Returns pairs (g_d, d) where g_d is the product of all monic irreducible factors of degree d.
pub fn distinct_degree_factorize(f: PrimeField, poly: &GfPoly) -> Vec<(GfPoly, usize)> {
    let mut out = Vec::new();
    let mut curr = poly.monic(f);
    let x = GfPoly::x(f);
    let mut h = x.clone();
    let mut d: usize = 1;

    while curr.deg() >= 2 * (d as isize) {
        h = h.pow_mod(f, f.p, &curr);
        let diff = h.sub(f, &x);
        let g = GfPoly::gcd(f, &diff, &curr);
        if g.deg() > 0 {
            out.push((g.monic(f), d));
            curr = curr.div_rem(f, &g).0.monic(f);
            h = h.rem(f, &curr);
        }
        d += 1;
    }

    if curr.deg() > 0 {
        let deg = curr.deg() as usize;
        out.push((curr.monic(f), deg));
    }

    out
}

fn random_poly(f: PrimeField, max_deg: usize, rng: &mut ChaCha8Rng) -> GfPoly {
    let mut coeffs = smallvec::SmallVec::with_capacity(max_deg + 1);
    for _ in 0..=max_deg {
        let v = rng.next_u64() % f.p;
        coeffs.push(v);
    }
    let mut p = GfPoly { coeffs };
    p.trim();
    p
}

/// Equal-Degree Factorization (EDF) via Cantor-Zassenhaus randomized splitting.
/// Splits a squarefree product of r irreducible polynomials each of exact degree d.
pub fn equal_degree_factorize(
    f: PrimeField,
    poly: &GfPoly,
    d: usize,
    seed: u64,
) -> Vec<GfPoly> {
    let mut work = alloc::vec![poly.monic(f)];
    let mut irreds = Vec::new();
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let x = GfPoly::x(f);

    while let Some(g) = work.pop() {
        let g_deg = g.deg() as usize;
        if g_deg == 0 {
            continue;
        }
        if g_deg == d {
            irreds.push(g.monic(f));
            continue;
        }

        // Precompute x^p mod g once per component g for fast Frobenius norm evaluation
        let xp = if f.p != 2 {
            x.pow_mod(f, f.p, &g)
        } else {
            GfPoly::zero()
        };

        let mut split_done = false;
        for _attempt in 0..64 {
            let a = random_poly(f, g_deg - 1, &mut rng);
            if a.deg() <= 0 {
                continue;
            }
            let g1 = GfPoly::gcd(f, &a, &g);
            if g1.deg() > 0 && (g1.deg() as usize) < g_deg {
                let g2 = g.div_rem(f, &g1).0.monic(f);
                work.push(g1.monic(f));
                work.push(g2);
                split_done = true;
                break;
            }

            let h = if f.p == 2 {
                // Characteristic 2 trace map: Tr(a) = sum_{k=0}^{d-1} a^(2^k) mod g
                let mut term = a.clone();
                let mut tr = a.clone();
                for _ in 1..d {
                    term = term.mul_mod(f, &term, &g);
                    tr = tr.add(f, &term);
                }
                tr
            } else {
                // Odd prime p: a^((p^d - 1)/2) - 1 mod g via u = a^((p-1)/2) then Frobenius norm
                let u = a.pow_mod(f, (f.p - 1) / 2, &g);
                let norm = GfPoly::frobenius_norm_mod(f, &u, &xp, d, &g);
                norm.sub(f, &GfPoly::one())
            };

            let g1 = GfPoly::gcd(f, &h, &g);
            if g1.deg() > 0 && (g1.deg() as usize) < g_deg {
                let g2 = g.div_rem(f, &g1).0.monic(f);
                work.push(g1.monic(f));
                work.push(g2);
                split_done = true;
                break;
            }
        }

        if !split_done {
            irreds.push(g.monic(f));
        }
    }

    irreds
}

/// Rabin's irreducibility test over GF(p) to verify every factor is genuinely irreducible.
pub fn rabin_is_irreducible(f: PrimeField, poly: &GfPoly) -> bool {
    let n = poly.deg();
    if n <= 0 {
        return false;
    }
    if n == 1 {
        return true;
    }
    let n = n as usize;
    let x = GfPoly::x(f);

    // Distinct prime divisors of n
    let mut primes = Vec::new();
    let mut rem = n;
    let mut d = 2usize;
    while d * d <= rem {
        if rem % d == 0 {
            primes.push(d);
            while rem % d == 0 {
                rem /= d;
            }
        }
        d += 1;
    }
    if rem > 1 {
        primes.push(rem);
    }

    // Compute x^(p^k) mod poly incrementally by Frobenius composition
    let xp = x.pow_mod(f, f.p, poly);
    let mut cur = xp.clone();
    let mut pow_idx = 1usize;

    // Collect x^(p^(n/q)) for each prime divisor q of n
    let mut check_exps: Vec<usize> = primes.iter().map(|&q| n / q).collect();
    check_exps.sort_unstable();
    check_exps.dedup();

    for target in check_exps {
        while pow_idx < target {
            cur = GfPoly::compose_mod(f, &cur, &xp, poly);
            pow_idx += 1;
        }
        let g = GfPoly::gcd(f, &cur.sub(f, &x), poly);
        if g.deg() > 0 {
            return false;
        }
    }

    while pow_idx < n {
        cur = GfPoly::compose_mod(f, &cur, &xp, poly);
        pow_idx += 1;
    }
    cur == x
}

/// Full Cantor-Zassenhaus factorization into canonical sorted irreducible factors with multiplicities.
pub fn factorize_gf_poly(f: PrimeField, poly: &GfPoly, seed: u64) -> Vec<Factor> {
    let sqfree = squarefree_factorize(f, poly);
    let mut all_factors: Vec<Factor> = Vec::new();

    for (sf_idx, sf) in sqfree.into_iter().enumerate() {
        let ddf = distinct_degree_factorize(f, &sf.poly);
        for (ddf_idx, (g_d, d)) in ddf.into_iter().enumerate() {
            let component_seed = seed
                .wrapping_add((sf_idx as u64 + 1).wrapping_mul(0x9e37_79b9_7f4a_7c15))
                ^ ((ddf_idx as u64 + 1).wrapping_mul(0xbf58_476d_1ce4_e5b9));
            let split = equal_degree_factorize(f, &g_d, d, component_seed);
            for irred in split {
                all_factors.push(Factor {
                    poly: irred.monic(f),
                    mult: sf.mult,
                });
            }
        }
    }

    all_factors.sort_by(|a, b| a.poly.cmp(&b.poly));
    // Merge identical irreducible factors if any came from separate squarefree branches
    let mut merged: Vec<Factor> = Vec::with_capacity(all_factors.len());
    for fac in all_factors {
        if let Some(last) = merged.last_mut() {
            if last.poly == fac.poly {
                last.mult += fac.mult;
                continue;
            }
        }
        merged.push(fac);
    }
    merged
}
