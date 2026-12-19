//! Affine integer constraint normalization, GCD tightening, and subsumption.

use smallvec::SmallVec;

use crate::simd::{row_abs_sum_simd, rows_are_opposite_simd};

pub type Coeffs = SmallVec<[i64; 16]>;

/// Linear inequality: `sum(a[j] * x_j) + c >= 0`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Ineq {
    pub a: Coeffs,
    pub c: i64,
}

/// Linear equality: `sum(a[j] * x_j) + c == 0`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EqRow {
    pub a: Coeffs,
    pub c: i64,
}

#[derive(Clone, Debug)]
pub struct PolySystem {
    pub num_vars: usize,
    pub eqs: Vec<EqRow>,
    pub ineqs: Vec<Ineq>,
}

#[inline]
pub fn gcd_i64(mut a: i64, mut b: i64) -> i64 {
    a = a.abs();
    b = b.abs();
    while b != 0 {
        let t = a % b;
        a = b;
        b = t;
    }
    if a == 0 { 1 } else { a }
}

pub fn row_gcd(a: &[i64]) -> i64 {
    let mut g = 0i64;
    for &v in a {
        if v != 0 {
            g = if g == 0 { v.abs() } else { gcd_i64(g, v) };
            if g == 1 {
                return 1;
            }
        }
    }
    g
}

pub enum NormStatus {
    Ok,
    Tautology,
    Infeasible,
}

impl Ineq {
    /// Normalize inequality by dividing coefficients by `g = gcd(a)` and tightening constant
    /// using `floor(c / g)` (since variables are integers!).
    pub fn normalize(&mut self) -> NormStatus {
        let g = row_gcd(&self.a);
        if g == 0 {
            return if self.c >= 0 {
                NormStatus::Tautology
            } else {
                NormStatus::Infeasible
            };
        }
        if g > 1 {
            for v in self.a.iter_mut() {
                *v /= g;
            }
            self.c = self.c.div_euclid(g);
        }
        NormStatus::Ok
    }

    pub fn abs_sum(&self) -> u64 {
        row_abs_sum_simd(&self.a)
    }
}

impl EqRow {
    pub fn normalize(&mut self) -> NormStatus {
        let g = row_gcd(&self.a);
        if g == 0 {
            return if self.c == 0 {
                NormStatus::Tautology
            } else {
                NormStatus::Infeasible
            };
        }
        if self.c % g != 0 {
            return NormStatus::Infeasible;
        }
        if g > 1 {
            for v in self.a.iter_mut() {
                *v /= g;
            }
            self.c /= g;
        }
        // Canonical sign: first non-zero coeff positive
        for &v in &self.a {
            if v != 0 {
                if v < 0 {
                    for x in self.a.iter_mut() {
                        *x = -*x;
                    }
                    self.c = -self.c;
                }
                break;
            }
        }
        NormStatus::Ok
    }
}

/// Normalize all constraints, remove tautologies, tighten duplicate parallel rows,
/// detect opposing contradictions (`a*x + c1 >= 0` and `-a*x + c2 >= 0` with `c1+c2 < 0`),
/// and promote tight opposing pairs (`c1 + c2 == 0`) to equalities.
pub fn simplify_system(sys: &mut PolySystem) -> bool {
    let mut clean_eqs = Vec::with_capacity(sys.eqs.len());
    for mut eq in sys.eqs.drain(..) {
        match eq.normalize() {
            NormStatus::Infeasible => return false,
            NormStatus::Tautology => {}
            NormStatus::Ok => {
                if !clean_eqs.contains(&eq) {
                    clean_eqs.push(eq);
                }
            }
        }
    }
    sys.eqs = clean_eqs;

    let mut clean_ineqs: Vec<Ineq> = Vec::with_capacity(sys.ineqs.len());
    for mut ineq in sys.ineqs.drain(..) {
        match ineq.normalize() {
            NormStatus::Infeasible => return false,
            NormStatus::Tautology => {}
            NormStatus::Ok => {
                // Check against existing normalized rows for parallel subsumption or contradiction
                let mut subsumed = false;
                let mut idx = 0;
                while idx < clean_ineqs.len() {
                    if clean_ineqs[idx].a == ineq.a {
                        // Keep tighter (smaller c)
                        if ineq.c < clean_ineqs[idx].c {
                            clean_ineqs[idx].c = ineq.c;
                        }
                        subsumed = true;
                        break;
                    }
                    if rows_are_opposite_simd(&clean_ineqs[idx].a, &ineq.a) {
                        let sum_c = clean_ineqs[idx].c + ineq.c;
                        if sum_c < 0 {
                            return false;
                        }
                        if sum_c == 0 {
                            // Tight squeeze => equality a*x + c == 0
                            let mut eq = EqRow {
                                a: ineq.a.clone(),
                                c: ineq.c,
                            };
                            if let NormStatus::Infeasible = eq.normalize() {
                                return false;
                            }
                            if !sys.eqs.contains(&eq) {
                                sys.eqs.push(eq);
                            }
                        }
                    }
                    idx += 1;
                }
                if !subsumed {
                    clean_ineqs.push(ineq);
                }
            }
        }
    }
    sys.ineqs = clean_ineqs;
    true
}
