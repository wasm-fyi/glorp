//! Polyhedral loop-nest data dependence test suite + bounded brute-force cross-oracle.

use crate::constraint::{Coeffs, EqRow, Ineq, PolySystem};

pub struct DepTestCase {
    pub tag: u64,
    pub sys: PolySystem,
    pub expected_sat: bool,
    pub brute_box: Option<(i64, i64)>,
}

fn cvec(vals: &[i64]) -> Coeffs {
    let mut c = Coeffs::new();
    for &v in vals {
        c.push(v);
    }
    c
}

fn le(lhs: &[i64], rhs: i64) -> Ineq {
    // sum(lhs[j]*x_j) <= rhs  <==>  -sum(lhs[j]*x_j) + rhs >= 0
    let mut a = Coeffs::with_capacity(lhs.len());
    for &v in lhs {
        a.push(-v);
    }
    Ineq { a, c: rhs }
}

fn ge(lhs: &[i64], rhs: i64) -> Ineq {
    // sum(lhs[j]*x_j) >= rhs  <==>  sum(lhs[j]*x_j) - rhs >= 0
    Ineq {
        a: cvec(lhs),
        c: -rhs,
    }
}

fn eq(lhs: &[i64], rhs: i64) -> EqRow {
    EqRow {
        a: cvec(lhs),
        c: -rhs,
    }
}

pub fn build_dependence_suite() -> Vec<DepTestCase> {
    let mut cases = Vec::new();

    // 1. 2D Jacobi / Wavefront flow dependence:
    //    Loop: 1 <= i, i' <= 64, 1 <= j, j' <= 64
    //    Write A[2i + j, i - j] vs Read A[2i' + j' - 1, i' - j' + 2] with lexicographic order i < i'
    cases.push(DepTestCase {
        tag: 1,
        sys: PolySystem {
            num_vars: 4, // i, j, ip, jp
            eqs: vec![
                eq(&[2, 1, -2, -1], -1),
                eq(&[1, -1, -1, 1], -2),
            ],
            ineqs: vec![
                ge(&[1, 0, 0, 0], 1), le(&[1, 0, 0, 0], 64),
                ge(&[0, 1, 0, 0], 1), le(&[0, 1, 0, 0], 64),
                ge(&[0, 0, 1, 0], 1), le(&[0, 0, 1, 0], 64),
                ge(&[0, 0, 0, 1], 1), le(&[0, 0, 0, 1], 64),
                ge(&[-1, 0, 1, 0], 1), // ip - i >= 1
            ],
        },
        expected_sat: true,
        brute_box: None,
    });

    // 2. GCD-infeasible dependence: 2i + 4j == 2i' + 4j' + 1 -> UNSAT
    cases.push(DepTestCase {
        tag: 2,
        sys: PolySystem {
            num_vars: 4,
            eqs: vec![eq(&[2, 4, -2, -4], 1)],
            ineqs: vec![
                ge(&[1, 0, 0, 0], 0), le(&[1, 0, 0, 0], 100),
                ge(&[0, 1, 0, 0], 0), le(&[0, 1, 0, 0], 100),
                ge(&[0, 0, 1, 0], 0), le(&[0, 0, 1, 0], 100),
                ge(&[0, 0, 0, 1], 0), le(&[0, 0, 0, 1], 100),
            ],
        },
        expected_sat: false,
        brute_box: None,
    });

    // 3. Real-SAT vs Integer-UNSAT parity wedge:
    //    1 <= 4x + 6y <= 2  AND  1 <= 4x - 6y <= 2  (real solution x=0.5, y=0; NO integer solution!)
    cases.push(DepTestCase {
        tag: 3,
        sys: PolySystem {
            num_vars: 2,
            eqs: vec![],
            ineqs: vec![
                ge(&[4, 6], 1), le(&[4, 6], 2),
                ge(&[4, -6], 1), le(&[4, -6], 2),
            ],
        },
        expected_sat: false,
        brute_box: Some((-4, 4)),
    });

    // 4. Gray-shadow splintering where integer solution EXISTS only on boundary slice:
    //    2x + 3y >= 5, -2x - 3y >= -6 (2x+3y in {5,6}), 3x - 2y >= 1, -3x + 2y >= -2 (3x-2y in {1,2})
    //    Real point exists; check integer: x=1, y=1 => 2+3=5, 3-2=1 -> SAT!
    cases.push(DepTestCase {
        tag: 4,
        sys: PolySystem {
            num_vars: 2,
            eqs: vec![],
            ineqs: vec![
                ge(&[2, 3], 5), le(&[2, 3], 6),
                ge(&[3, -2], 1), le(&[3, -2], 2),
                ge(&[1, 0], -3), le(&[1, 0], 3),
                ge(&[0, 1], -3), le(&[0, 1], 3),
            ],
        },
        expected_sat: true,
        brute_box: Some((-3, 3)),
    });

    // 5. Narrow 2D diamond with NO integer point (Real SAT, Dark UNSAT, Gray UNSAT):
    //    3x - 4y >= 1, 3x - 4y <= 2, 3x + 4y >= 5, 3x + 4y <= 6
    //    Sum: 6x in [6, 8] => x=1; then 3-4y in [1,2] => 4y in [1,2] (no integer y!) -> UNSAT!
    cases.push(DepTestCase {
        tag: 5,
        sys: PolySystem {
            num_vars: 2,
            eqs: vec![],
            ineqs: vec![
                ge(&[3, -4], 1), le(&[3, -4], 2),
                ge(&[3, 4], 5), le(&[3, 4], 6),
            ],
        },
        expected_sat: false,
        brute_box: Some((-4, 4)),
    });

    // 6. Cholesky triangular loop dependence (3 vars + 3 vars -> 6 vars, coupled equalities):
    //    0 <= k < j < i < 32, 0 <= k' < j' < i' < 32
    //    Write A[i, k] == Read A[j', k'] with i' == i, j' > j
    cases.push(DepTestCase {
        tag: 6,
        sys: PolySystem {
            num_vars: 6, // i, j, k, ip, jp, kp
            eqs: vec![
                eq(&[1, 0, 0, 0, -1, 0], 0), // i == jp
                eq(&[0, 0, 1, 0, 0, -1], 0), // k == kp
                eq(&[1, 0, 0, -1, 0, 0], 0), // i == ip
            ],
            ineqs: vec![
                ge(&[0, 0, 1, 0, 0, 0], 0),     // k >= 0
                ge(&[0, 1, -1, 0, 0, 0], 1),    // j > k
                ge(&[1, -1, 0, 0, 0, 0], 1),    // i > j
                le(&[1, 0, 0, 0, 0, 0], 31),    // i <= 31
                ge(&[0, 0, 0, 0, 0, 1], 0),     // kp >= 0
                ge(&[0, 0, 0, 0, 1, -1], 1),    // jp > kp
                ge(&[0, 0, 0, 1, -1, 0], 1),    // ip > jp -> impossible since ip == i == jp!
                le(&[0, 0, 0, 1, 0, 0], 31),
            ],
        },
        expected_sat: false, // ip > jp contradicts i == ip and i == jp!
        brute_box: None,
    });

    // 7. Mod-hat non-unit equality system: 3x + 5y - 7z = 11, 2x - 3y + 4z = 3, 0 <= x,y,z <= 15
    //    Unique solution in box: (x=3, y=13, z=9)
    cases.push(DepTestCase {
        tag: 7,
        sys: PolySystem {
            num_vars: 3,
            eqs: vec![
                eq(&[3, 5, -7], 11),
                eq(&[2, -3, 4], 3),
            ],
            ineqs: vec![
                ge(&[1, 0, 0], 0), le(&[1, 0, 0], 15),
                ge(&[0, 1, 0], 0), le(&[0, 1, 0], 15),
                ge(&[0, 0, 1], 0), le(&[0, 0, 1], 15),
            ],
        },
        expected_sat: true,
        brute_box: Some((0, 15)),
    });

    // 8. 3D Polyhedral Tile Intersection (coupled 3-variable non-unit inequalities, Dark Shadow SAT)
    cases.push(DepTestCase {
        tag: 8,
        sys: PolySystem {
            num_vars: 3,
            eqs: vec![],
            ineqs: vec![
                ge(&[2, 3, -1], 4), le(&[2, 3, -1], 20),
                ge(&[-1, 2, 3], 2), le(&[-1, 2, 3], 18),
                ge(&[3, -1, 2], 1), le(&[3, -1, 2], 15),
                ge(&[1, 0, 0], -2), le(&[1, 0, 0], 5),
                ge(&[0, 1, 0], -2), le(&[0, 1, 0], 5),
                ge(&[0, 0, 1], -2), le(&[0, 0, 1], 5),
            ],
        },
        expected_sat: true,
        brute_box: Some((-2, 5)),
    });

    // 9. Skewed 4D loop nest anti-dependence (SAT)
    cases.push(DepTestCase {
        tag: 9,
        sys: PolySystem {
            num_vars: 4,
            eqs: vec![eq(&[2, -1, -2, 1], 3)],
            ineqs: vec![
                ge(&[1, 0, 0, 0], 0), le(&[1, 0, 0, 0], 20),
                ge(&[0, 1, 0, 0], 0), le(&[0, 1, 0, 0], 20),
                ge(&[0, 0, 1, 0], 0), le(&[0, 0, 1, 0], 20),
                ge(&[0, 0, 0, 1], 0), le(&[0, 0, 0, 1], 20),
                ge(&[-1, 0, 1, 0], 1),
                le(&[0, 1, 0, -1], 5),
                ge(&[0, 1, 0, -1], -5),
            ],
        },
        expected_sat: true,
        brute_box: None,
    });

    cases
}

/// Independent brute-force integer point verifier for bounded 2D/3D cases.
pub fn brute_force_sat(sys: &PolySystem, lo: i64, hi: i64) -> bool {
    fn rec(sys: &PolySystem, pt: &mut Vec<i64>, lo: i64, hi: i64) -> bool {
        let d = pt.len();
        if d == sys.num_vars {
            for eq in &sys.eqs {
                let s: i64 = eq.a.iter().zip(pt.iter()).map(|(a, x)| a * x).sum::<i64>() + eq.c;
                if s != 0 {
                    return false;
                }
            }
            for ineq in &sys.ineqs {
                let s: i64 = ineq.a.iter().zip(pt.iter()).map(|(a, x)| a * x).sum::<i64>() + ineq.c;
                if s < 0 {
                    return false;
                }
            }
            return true;
        }
        for v in lo..=hi {
            pt.push(v);
            if rec(sys, pt, lo, hi) {
                return true;
            }
            pt.pop();
        }
        false
    }
    let mut pt = Vec::with_capacity(sys.num_vars);
    rec(sys, &mut pt, lo, hi)
}
