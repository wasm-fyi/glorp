use alloc::vec::Vec;
use smallvec::SmallVec;

pub const MAX_VARS: usize = 12;

/// Linear inequality: sum_{i} coeffs[i] * x_i + constant <= 0
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinIneq {
    pub coeffs: SmallVec<[i64; MAX_VARS]>,
    pub constant: i64,
}

impl LinIneq {
    pub fn new(nvars: usize) -> Self {
        let mut coeffs = SmallVec::new();
        coeffs.resize(nvars, 0);
        Self { coeffs, constant: 0 }
    }

    pub fn from_le(nvars: usize, terms: &[(usize, i64)], constant: i64) -> Self {
        let mut ineq = Self::new(nvars);
        for &(var, c) in terms {
            if var < nvars {
                ineq.coeffs[var] += c;
            }
        }
        ineq.constant = constant;
        ineq.normalize();
        ineq
    }

    /// Negate `sum c_i x_i + k <= 0` over integers => `sum (-c_i) x_i + (1 - k) <= 0`
    pub fn negate_int(&self) -> Self {
        let mut out = Self::new(self.coeffs.len());
        for (i, &c) in self.coeffs.iter().enumerate() {
            out.coeffs[i] = -c;
        }
        out.constant = 1 - self.constant;
        out.normalize();
        out
    }

    pub fn is_all_zero(&self) -> bool {
        self.coeffs.iter().all(|&c| c == 0)
    }

    pub fn normalize(&mut self) {
        let mut g: u64 = 0;
        for &c in &self.coeffs {
            g = gcd_u64(g, c.unsigned_abs());
        }
        if g > 1 {
            // Integer tightening: floor(constant / g) when dividing <= 0 by positive g!
            let gi = g as i64;
            for c in &mut self.coeffs {
                *c /= gi;
            }
            // Wait: if sum c_i x_i + k <= 0 and g | all c_i, then sum (c_i/g) x_i <= -k/g,
            // so sum (c_i/g) x_i <= floor(-k/g) = -ceil(k/g), so constant becomes ceil(k/g)!
            self.constant = div_ceil_i64(self.constant, gi);
        }
    }
}

fn gcd_u64(mut a: u64, mut b: u64) -> u64 {
    while b != 0 {
        let t = a % b;
        a = b;
        b = t;
    }
    a
}

fn div_ceil_i64(a: i64, b: i64) -> i64 {
    let q = a / b;
    let r = a % b;
    if r > 0 {
        q + 1
    } else {
        q
    }
}

/// Checks whether `hyps => goal` holds over integers using Fourier-Motzkin elimination.
/// Returns `true` if `hyps /\ !goal` is unsatisfiable.
pub fn check_entails(hyps: &[LinIneq], goal: &LinIneq) -> bool {
    let nvars = goal.coeffs.len();
    let mut sys: Vec<LinIneq> = Vec::with_capacity(hyps.len() + 1);
    for h in hyps {
        let mut c = h.clone();
        if c.coeffs.len() < nvars {
            c.coeffs.resize(nvars, 0);
        }
        c.normalize();
        if c.is_all_zero() {
            if c.constant > 0 {
                return true; // Contradictory hypotheses entail anything
            }
            continue;
        }
        sys.push(c);
    }

    let neg = goal.negate_int();
    if neg.is_all_zero() {
        return neg.constant > 0;
    }
    sys.push(neg);

    for v in 0..nvars {
        let mut pos: Vec<LinIneq> = Vec::new();
        let mut negs: Vec<LinIneq> = Vec::new();
        let mut zero: Vec<LinIneq> = Vec::new();

        for ineq in sys.into_iter() {
            let cv = ineq.coeffs[v];
            if cv > 0 {
                pos.push(ineq);
            } else if cv < 0 {
                negs.push(ineq);
            } else {
                zero.push(ineq);
            }
        }

        let mut next = zero;
        for p in &pos {
            let cp = p.coeffs[v];
            for n in &negs {
                let cn = -n.coeffs[v]; // positive
                let mut comb = LinIneq::new(nvars);
                let mut overflow = false;
                for i in 0..nvars {
                    if i == v {
                        continue;
                    }
                    let t1 = p.coeffs[i].checked_mul(cn);
                    let t2 = n.coeffs[i].checked_mul(cp);
                    match (t1, t2) {
                        (Some(a), Some(b)) => {
                            if let Some(s) = a.checked_add(b) {
                                comb.coeffs[i] = s;
                            } else {
                                overflow = true;
                                break;
                            }
                        }
                        _ => {
                            overflow = true;
                            break;
                        }
                    }
                }
                if overflow {
                    continue;
                }
                if let (Some(k1), Some(k2)) = (p.constant.checked_mul(cn), n.constant.checked_mul(cp)) {
                    if let Some(ks) = k1.checked_add(k2) {
                        comb.constant = ks;
                    } else {
                        continue;
                    }
                } else {
                    continue;
                }
                comb.normalize();
                if comb.is_all_zero() {
                    if comb.constant > 0 {
                        return true; // Contradiction found => entailed!
                    }
                    continue; // Tautology 0 + c <= 0 with c <= 0
                }
                if !next.contains(&comb) && next.len() < 96 {
                    next.push(comb);
                }
            }
        }
        sys = next;
        if sys.is_empty() {
            break;
        }
    }

    for ineq in &sys {
        if ineq.is_all_zero() && ineq.constant > 0 {
            return true;
        }
    }
    false
}
