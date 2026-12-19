use alloc::vec::Vec;

use crate::lit::{Lit, WcnfInstance};

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed)
    }

    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }

    fn range(&mut self, n: u32) -> u32 {
        (self.next_u64() % (n as u64)) as u32
    }
}

/// Family 1: Weighted Max-Cut on sparse & circulant graphs.
/// Each edge (u, v) with weight w yields two soft clauses: (x_u v x_v) and (~x_u v ~x_v).
/// Cutting (u, v) satisfies both; not cutting falsifies exactly 1 clause (cost w).
fn build_weighted_maxcut(n: u32, extra_edges: u32, seed: u64, check_bf: bool) -> WcnfInstance {
    let mut inst = WcnfInstance::new(n, check_bf);
    let mut rng = Rng::new(seed);
    // Break symmetry by fixing vertex 0 = true (hard unit clause)
    inst.add_hard(&[Lit::pos(0)]);

    // Circulant ring + chords
    for i in 0..n {
        let j = (i + 1) % n;
        let w = 1 + (rng.next_u64() % 11);
        inst.add_soft(&[Lit::pos(i), Lit::pos(j)], w);
        inst.add_soft(&[Lit::neg(i), Lit::neg(j)], w);

        let k = (i + 3) % n;
        if i < k {
            let w2 = 2 + (rng.next_u64() % 17);
            inst.add_soft(&[Lit::pos(i), Lit::pos(k)], w2);
            inst.add_soft(&[Lit::neg(i), Lit::neg(k)], w2);
        }
    }

    // Random additional weighted edges
    for _ in 0..extra_edges {
        let u = rng.range(n);
        let mut v = rng.range(n);
        if u == v {
            v = (u + 1) % n;
        }
        let w = 1 + (rng.next_u64() % 23);
        inst.add_soft(&[Lit::pos(u), Lit::pos(v)], w);
        inst.add_soft(&[Lit::neg(u), Lit::neg(v)], w);
    }

    inst
}

/// Family 2: Weighted Minimum Vertex Cover on random graphs.
/// Hard clauses: (x_u v x_v) for every edge.
/// Soft unit clauses: (~x_v) with vertex weight w_v (tiered weights for stratification).
fn build_weighted_mvc(n: u32, m_edges: u32, seed: u64, check_bf: bool) -> WcnfInstance {
    let mut inst = WcnfInstance::new(n, check_bf);
    let mut rng = Rng::new(seed);
    let tiers: [u64; 5] = [1, 4, 15, 50, 180];

    for v in 0..n {
        let base = tiers[(rng.next_u64() as usize) % tiers.len()];
        let jitter = rng.next_u64() % 7;
        inst.add_soft(&[Lit::neg(v)], base + jitter);
    }

    // Connected backbone + random edges
    for i in 0..n {
        let j = (i + 1) % n;
        inst.add_hard(&[Lit::pos(i), Lit::pos(j)]);
    }
    for _ in 0..m_edges {
        let u = rng.range(n);
        let mut v = rng.range(n);
        if u == v {
            v = (u + 2) % n;
        }
        inst.add_hard(&[Lit::pos(u), Lit::pos(v)]);
    }

    inst
}

/// Family 3: Tiered Package Dependency & Feature Upgrade Optimization.
/// Models packages with hard `requires`, `conflicts`, and `alternative` constraints,
/// plus heavily stratified soft preferences (critical security updates w=1000,
/// keep installed w=100, avoid downgrades w=25, optional plugins w=3..11).
fn build_package_upgrade(num_pkgs: u32, seed: u64, check_bf: bool) -> WcnfInstance {
    let mut inst = WcnfInstance::new(num_pkgs, check_bf);
    let mut rng = Rng::new(seed);

    // Hard dependency chains: pkg i requires (pkg j or pkg k)
    for i in 0..num_pkgs {
        if i + 2 < num_pkgs && (rng.next_u64() % 3) != 0 {
            let j = i + 1 + rng.range((num_pkgs - i - 1).min(5));
            let k = i + 1 + rng.range((num_pkgs - i - 1).min(5));
            if j == k {
                inst.add_hard(&[Lit::neg(i), Lit::pos(j)]);
            } else {
                inst.add_hard(&[Lit::neg(i), Lit::pos(j), Lit::pos(k)]);
            }
        }
    }

    // Hard mutual-exclusion conflicts between incompatible versions
    let num_conflicts = (num_pkgs * 3) / 4;
    for _ in 0..num_conflicts {
        let u = rng.range(num_pkgs);
        let mut v = rng.range(num_pkgs);
        if u == v {
            v = (u + 1) % num_pkgs;
        }
        inst.add_hard(&[Lit::neg(u), Lit::neg(v)]);
    }

    // Stratified soft preferences
    for i in 0..num_pkgs {
        let r = rng.next_u64() % 10;
        if r < 2 {
            // Critical package wanted installed (high stratum)
            inst.add_soft(&[Lit::pos(i)], 1000 + (rng.next_u64() % 50));
        } else if r < 5 {
            // Currently installed: prefer keeping
            inst.add_soft(&[Lit::pos(i)], 100 + (rng.next_u64() % 20));
        } else if r < 8 {
            // Prefer keeping system lean (not installing)
            inst.add_soft(&[Lit::neg(i)], 25 + (rng.next_u64() % 10));
        } else {
            // Optional plugin pair synergy (binary soft clause)
            let partner = (i + 3) % num_pkgs;
            inst.add_soft(&[Lit::pos(i), Lit::pos(partner)], 3 + (rng.next_u64() % 9));
        }
    }

    inst
}

/// Family 4: Weighted Partial Max-3SAT with hard backbone + stratified weighted soft 3-clauses.
fn build_wpms_3sat(
    n: u32,
    num_hard: u32,
    num_soft: u32,
    seed: u64,
    check_bf: bool,
) -> WcnfInstance {
    let mut inst = WcnfInstance::new(n, check_bf);
    let mut rng = Rng::new(seed);

    // Plant a feasible solution for the hard clauses so the instance is guaranteed satisfiable
    let mut planted = Vec::with_capacity(n as usize);
    for _ in 0..n {
        planted.push((rng.next_u64() & 1) != 0);
    }

    for _ in 0..num_hard {
        let v0 = rng.range(n);
        let mut v1 = rng.range(n);
        if v1 == v0 {
            v1 = (v0 + 1) % n;
        }
        let mut v2 = rng.range(n);
        while v2 == v0 || v2 == v1 {
            v2 = (v2 + 1) % n;
        }
        let s0 = (rng.next_u64() & 1) != 0;
        let s1 = (rng.next_u64() & 1) != 0;
        // Force literal 2 to satisfy planted if neither 0 nor 1 does
        let sat0 = planted[v0 as usize] != s0;
        let sat1 = planted[v1 as usize] != s1;
        let s2 = if sat0 || sat1 {
            (rng.next_u64() & 1) != 0
        } else {
            !planted[v2 as usize]
        };
        inst.add_hard(&[
            Lit::from_var(v0, s0),
            Lit::from_var(v1, s1),
            Lit::from_var(v2, s2),
        ]);
    }

    // Stratified soft clauses (mix of unit, binary, and ternary soft clauses)
    let weight_strata: [u64; 4] = [1, 7, 31, 127];
    for c in 0..num_soft {
        let w = weight_strata[(c as usize) % weight_strata.len()] + (rng.next_u64() % 5);
        let arity = match c % 4 {
            0 => 1,
            1 => 2,
            _ => 3,
        };
        let v0 = rng.range(n);
        let s0 = (rng.next_u64() & 1) != 0;
        if arity == 1 {
            inst.add_soft(&[Lit::from_var(v0, s0)], w);
        } else if arity == 2 {
            let mut v1 = rng.range(n);
            if v1 == v0 {
                v1 = (v0 + 1) % n;
            }
            let s1 = (rng.next_u64() & 1) != 0;
            inst.add_soft(&[Lit::from_var(v0, s0), Lit::from_var(v1, s1)], w);
        } else {
            let mut v1 = rng.range(n);
            if v1 == v0 {
                v1 = (v0 + 1) % n;
            }
            let mut v2 = rng.range(n);
            while v2 == v0 || v2 == v1 {
                v2 = (v2 + 1) % n;
            }
            let s1 = (rng.next_u64() & 1) != 0;
            let s2 = (rng.next_u64() & 1) != 0;
            inst.add_soft(
                &[
                    Lit::from_var(v0, s0),
                    Lit::from_var(v1, s1),
                    Lit::from_var(v2, s2),
                ],
                w,
            );
        }
    }

    inst
}

/// Generate the complete deterministic suite of Weighted Partial MaxSAT benchmarks.
pub fn build_benchmark_suite() -> Vec<WcnfInstance> {
    let mut suite = Vec::new();

    // Small exact-optimality verification instances (checked against 2^n brute force)
    suite.push(build_weighted_maxcut(10, 14, 0x1111_2222_3333_4444, true));
    suite.push(build_weighted_mvc(12, 24, 0x5555_6666_7777_8888, true));
    suite.push(build_package_upgrade(12, 0x9999_aaaa_bbbb_cccc, true));
    suite.push(build_wpms_3sat(11, 22, 30, 0xdddd_eeee_ffff_1234, true));

    // Production-scale Weighted Max-Cut
    suite.push(build_weighted_maxcut(20, 32, 0x243f_6a88_85a3_08d3, false));
    suite.push(build_weighted_maxcut(22, 36, 0x1319_8a2e_0370_7344, false));

    // Production-scale Weighted Minimum Vertex Cover (5 weight strata)
    suite.push(build_weighted_mvc(36, 95, 0xa409_3822_299f_31d0, false));
    suite.push(build_weighted_mvc(44, 120, 0x082e_fa98_ec4e_6c89, false));

    // Production-scale Tiered Package Dependency Upgrades (4 weight tiers)
    suite.push(build_package_upgrade(48, 0x4528_21e6_38d0_1377, false));
    suite.push(build_package_upgrade(64, 0xbe54_66cf_34e9_0c6c, false));

    // Production-scale Weighted Partial Max-3SAT (multi-stratum)
    suite.push(build_wpms_3sat(28, 70, 80, 0xc0ac_29b7_c97c_50dd, false));
    suite.push(build_wpms_3sat(32, 82, 92, 0x3f84_d5b5_b547_0917, false));

    suite
}
