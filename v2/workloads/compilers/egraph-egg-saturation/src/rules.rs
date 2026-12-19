//! Comprehensive bidirectional algebraic, strength-reduction, and Hacker's Delight
//! bit-twiddling rewrite rule suite (sound over 32-bit modular bitvectors).

use crate::egraph::EGraph;
use crate::ematch::{Rewrite, Subst};
use crate::lang::{ENode, Op};
use crate::union_find::Id;

fn is_nonzero(eg: &EGraph, id: Id) -> bool {
    eg.classes
        .get(&eg.find(id))
        .map_or(false, |c| c.data.is_nonzero())
}

fn const_val(eg: &EGraph, id: Id) -> Option<u32> {
    eg.classes.get(&eg.find(id)).and_then(|c| c.data.constant)
}

/// Builds the full suite of 58 sound 32-bit modular arithmetic & bit-twiddling rewrite rules.
pub fn build_rules() -> Vec<Rewrite> {
    let mut rules: Vec<Rewrite> = Vec::with_capacity(64);

    // --- Commutativity (bidirectional via single rule) ---
    rules.push(Rewrite::new("add-comm", "(+ ?a ?b)", "(+ ?b ?a)"));
    rules.push(Rewrite::new("mul-comm", "(* ?a ?b)", "(* ?b ?a)"));
    rules.push(Rewrite::new("and-comm", "(& ?a ?b)", "(& ?b ?a)"));
    rules.push(Rewrite::new("or-comm", "(| ?a ?b)", "(| ?b ?a)"));
    rules.push(Rewrite::new("xor-comm", "(^ ?a ?b)", "(^ ?b ?a)"));
    rules.push(Rewrite::new("minu-comm", "(minu ?a ?b)", "(minu ?b ?a)"));
    rules.push(Rewrite::new("maxu-comm", "(maxu ?a ?b)", "(maxu ?b ?a)"));

    // --- Associativity (bidirectional) ---
    rules.push(Rewrite::new("add-assoc-r", "(+ (+ ?a ?b) ?c)", "(+ ?a (+ ?b ?c))"));
    rules.push(Rewrite::new("add-assoc-l", "(+ ?a (+ ?b ?c))", "(+ (+ ?a ?b) ?c)"));
    rules.push(Rewrite::new("mul-assoc-r", "(* (* ?a ?b) ?c)", "(* ?a (* ?b ?c))"));
    rules.push(Rewrite::new("mul-assoc-l", "(* ?a (* ?b ?c))", "(* (* ?a ?b) ?c)"));
    rules.push(Rewrite::new("and-assoc-r", "(& (& ?a ?b) ?c)", "(& ?a (& ?b ?c))"));
    rules.push(Rewrite::new("or-assoc-r", "(| (| ?a ?b) ?c)", "(| ?a (| ?b ?c))"));
    rules.push(Rewrite::new("xor-assoc-r", "(^ (^ ?a ?b) ?c)", "(^ ?a (^ ?b ?c))"));
    rules.push(Rewrite::new("xor-assoc-l", "(^ ?a (^ ?b ?c))", "(^ (^ ?a ?b) ?c)"));

    // --- Identities, Annihilators, & Cancellation ---
    rules.push(Rewrite::new("add-zero", "(+ ?a 0)", "?a"));
    rules.push(Rewrite::new("sub-zero", "(- ?a 0)", "?a"));
    rules.push(Rewrite::new("sub-self", "(- ?a ?a)", "0"));
    rules.push(Rewrite::new("sub-to-add-neg", "(- ?a ?b)", "(+ ?a (neg ?b))"));
    rules.push(Rewrite::new("add-neg-to-sub", "(+ ?a (neg ?b))", "(- ?a ?b)"));
    rules.push(Rewrite::new("add-sub-cancel", "(+ (- ?a ?b) ?b)", "?a"));
    rules.push(Rewrite::new("sub-add-cancel", "(- (+ ?a ?b) ?b)", "?a"));
    rules.push(Rewrite::new("neg-neg", "(neg (neg ?a))", "?a"));
    rules.push(Rewrite::new("neg-zero", "(neg 0)", "0"));
    rules.push(Rewrite::new("mul-zero", "(* ?a 0)", "0"));
    rules.push(Rewrite::new("mul-one", "(* ?a 1)", "?a"));
    rules.push(Rewrite::new("mul-two", "(* ?a 2)", "(<< ?a 1)"));
    rules.push(Rewrite::new("add-self", "(+ ?a ?a)", "(<< ?a 1)"));
    rules.push(Rewrite::new("shl-one-to-add", "(<< ?a 1)", "(+ ?a ?a)"));
    rules.push(Rewrite::new("div-one", "(/ ?a 1)", "?a"));
    rules.push(Rewrite::new("rem-one", "(% ?a 1)", "0"));
    rules.push(Rewrite::conditional(
        "div-self",
        "(/ ?a ?a)",
        "1",
        |eg, s| is_nonzero(eg, s.get(0)),
    ));
    rules.push(Rewrite::conditional(
        "rem-self",
        "(% ?a ?a)",
        "0",
        |eg, s| is_nonzero(eg, s.get(0)),
    ));

    // --- Distributivity & Factoring (bidirectional) ---
    rules.push(Rewrite::new(
        "mul-add-factor",
        "(+ (* ?a ?b) (* ?a ?c))",
        "(* ?a (+ ?b ?c))",
    ));
    rules.push(Rewrite::new(
        "mul-sub-factor",
        "(- (* ?a ?b) (* ?a ?c))",
        "(* ?a (- ?b ?c))",
    ));
    rules.push(Rewrite::new(
        "mul-add-dist",
        "(* ?a (+ ?b ?c))",
        "(+ (* ?a ?b) (* ?a ?c))",
    ));

    // --- Bitwise Identities, Absorption, De Morgan & Boolean Algebra ---
    rules.push(Rewrite::new("and-zero", "(& ?a 0)", "0"));
    rules.push(Rewrite::new("and-allones", "(& ?a 0xffffffff)", "?a"));
    rules.push(Rewrite::new("and-self", "(& ?a ?a)", "?a"));
    rules.push(Rewrite::new("and-not-self", "(& ?a (~ ?a))", "0"));
    rules.push(Rewrite::new("or-zero", "(| ?a 0)", "?a"));
    rules.push(Rewrite::new("or-allones", "(| ?a 0xffffffff)", "0xffffffff"));
    rules.push(Rewrite::new("or-self", "(| ?a ?a)", "?a"));
    rules.push(Rewrite::new("or-not-self", "(| ?a (~ ?a))", "0xffffffff"));
    rules.push(Rewrite::new("xor-zero", "(^ ?a 0)", "?a"));
    rules.push(Rewrite::new("xor-self", "(^ ?a ?a)", "0"));
    rules.push(Rewrite::new("xor-allones", "(^ ?a 0xffffffff)", "(~ ?a)"));
    rules.push(Rewrite::new("not-not", "(~ (~ ?a))", "?a"));
    rules.push(Rewrite::new("and-or-absorb", "(& ?a (| ?a ?b))", "?a"));
    rules.push(Rewrite::new("or-and-absorb", "(| ?a (& ?a ?b))", "?a"));
    rules.push(Rewrite::new(
        "demorgan-and",
        "(~ (& ?a ?b))",
        "(| (~ ?a) (~ ?b))",
    ));
    rules.push(Rewrite::new(
        "demorgan-and-rev",
        "(| (~ ?a) (~ ?b))",
        "(~ (& ?a ?b))",
    ));
    rules.push(Rewrite::new(
        "demorgan-or",
        "(~ (| ?a ?b))",
        "(& (~ ?a) (~ ?b))",
    ));
    rules.push(Rewrite::new(
        "demorgan-or-rev",
        "(& (~ ?a) (~ ?b))",
        "(~ (| ?a ?b))",
    ));
    rules.push(Rewrite::new(
        "and-or-factor",
        "(| (& ?a ?b) (& ?a ?c))",
        "(& ?a (| ?b ?c))",
    ));
    rules.push(Rewrite::new(
        "xor-to-or-sub-and",
        "(- (| ?a ?b) (& ?a ?b))",
        "(^ ?a ?b)",
    ));

    // --- Hacker's Delight Mixed Arithmetic / Bit-Twiddling Identities ---
    // -(~x) == x + 1, ~(-x) == x - 1, -x == (~x) + 1
    rules.push(Rewrite::new("hd-neg-not", "(neg (~ ?a))", "(+ ?a 1)"));
    rules.push(Rewrite::new("hd-not-neg", "(~ (neg ?a))", "(- ?a 1)"));
    rules.push(Rewrite::new("hd-neg-to-not-inc", "(neg ?a)", "(+ (~ ?a) 1)"));
    rules.push(Rewrite::new("hd-not-inc-to-neg", "(+ (~ ?a) 1)", "(neg ?a)"));
    // (a + b) == (a ^ b) + 2*(a & b)  and  (a + b) - (a ^ b) == (a & b) << 1
    rules.push(Rewrite::new(
        "hd-add-xor-and",
        "(+ (^ ?a ?b) (<< (& ?a ?b) 1))",
        "(+ ?a ?b)",
    ));
    rules.push(Rewrite::new(
        "hd-or-plus-and",
        "(+ (| ?a ?b) (& ?a ?b))",
        "(+ ?a ?b)",
    ));
    // Masked mux: ((a ^ b) & m) ^ b == (a & m) | (b & ~m)
    rules.push(Rewrite::new(
        "hd-bit-mux",
        "(| (& ?a ?m) (& ?b (~ ?m)))",
        "(^ (& (^ ?a ?b) ?m) ?b)",
    ));
    // Shift identities
    rules.push(Rewrite::new("shl-zero", "(<< ?a 0)", "?a"));
    rules.push(Rewrite::new("shru-zero", "(>> ?a 0)", "?a"));
    rules.push(Rewrite::new("rotl-zero", "(rotl ?a 0)", "?a"));
    // (x << k) | (x >> (32 - k)) -> rotl(x, k)
    rules.push(Rewrite::dynamic(
        "hd-or-shifts-to-rotl",
        "(| (<< ?a ?k1) (>> ?a ?k2))",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let Some(k1) = const_val(eg, s.get(1)) else {
                return false;
            };
            let Some(k2) = const_val(eg, s.get(2)) else {
                return false;
            };
            if k1 > 0 && k1 < 32 && k2 == 32 - k1 {
                let rot = eg.add(ENode::binary(Op::Rotl, s.get(0), s.get(1)));
                return eg.union(eclass, rot);
            }
            false
        },
    ));
    // Combine nested shifts: (a << k1) << k2 -> a << (k1 + k2) when k1+k2 < 32
    rules.push(Rewrite::dynamic(
        "shl-shl-merge",
        "(<< (<< ?a ?k1) ?k2)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let (Some(k1), Some(k2)) = (const_val(eg, s.get(1)), const_val(eg, s.get(2))) else {
                return false;
            };
            if k1 < 32 && k2 < 32 && k1 + k2 < 32 {
                let c = eg.add(ENode::constant(k1 + k2));
                let sh = eg.add(ENode::binary(Op::Shl, s.get(0), c));
                return eg.union(eclass, sh);
            }
            false
        },
    ));
    rules.push(Rewrite::dynamic(
        "shru-shru-merge",
        "(>> (>> ?a ?k1) ?k2)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let (Some(k1), Some(k2)) = (const_val(eg, s.get(1)), const_val(eg, s.get(2))) else {
                return false;
            };
            if k1 < 32 && k2 < 32 && k1 + k2 < 32 {
                let c = eg.add(ENode::constant(k1 + k2));
                let sh = eg.add(ENode::binary(Op::ShrU, s.get(0), c));
                return eg.union(eclass, sh);
            }
            false
        },
    ));

    // --- Strength Reduction (dynamic power-of-two rules) ---
    rules.push(Rewrite::dynamic(
        "mul-pow2-to-shl",
        "(* ?a ?k)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let Some(cls) = eg.classes.get(&eg.find(s.get(1))) else {
                return false;
            };
            if let Some(shift) = cls.data.is_power_of_two() {
                if shift >= 1 {
                    let c = eg.add(ENode::constant(shift));
                    let sh = eg.add(ENode::binary(Op::Shl, s.get(0), c));
                    return eg.union(eclass, sh);
                }
            }
            false
        },
    ));
    rules.push(Rewrite::dynamic(
        "divu-pow2-to-shru",
        "(/ ?a ?k)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let Some(cls) = eg.classes.get(&eg.find(s.get(1))) else {
                return false;
            };
            if let Some(shift) = cls.data.is_power_of_two() {
                if shift >= 1 {
                    let c = eg.add(ENode::constant(shift));
                    let sh = eg.add(ENode::binary(Op::ShrU, s.get(0), c));
                    return eg.union(eclass, sh);
                }
            }
            false
        },
    ));
    rules.push(Rewrite::dynamic(
        "remu-pow2-to-and",
        "(% ?a ?k)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let Some(cls) = eg.classes.get(&eg.find(s.get(1))) else {
                return false;
            };
            if let Some(shift) = cls.data.is_power_of_two() {
                let mask = (1u32 << shift).wrapping_sub(1);
                let c = eg.add(ENode::constant(mask));
                let m = eg.add(ENode::binary(Op::And, s.get(0), c));
                return eg.union(eclass, m);
            }
            false
        },
    ));
    // Redundant mask elimination via known-bits analysis: (a & m) -> a if all 0-bits of m are already known-zero in a!
    rules.push(Rewrite::dynamic(
        "knownbits-and-redundant",
        "(& ?a ?m)",
        |eg: &mut EGraph, eclass: Id, s: &Subst| {
            let Some(mask) = const_val(eg, s.get(1)) else {
                return false;
            };
            let a_id = eg.find(s.get(0));
            if let Some(cls) = eg.classes.get(&a_id) {
                if (!mask & !cls.data.known_zero) == 0 {
                    return eg.union(eclass, a_id);
                }
            }
            false
        },
    ));

    // --- Select & Min/Max Identities ---
    rules.push(Rewrite::new("select-same", "(select ?c ?a ?a)", "?a"));
    rules.push(Rewrite::new("select-true", "(select 1 ?a ?b)", "?a"));
    rules.push(Rewrite::new("select-false", "(select 0 ?a ?b)", "?b"));
    rules.push(Rewrite::new("minu-self", "(minu ?a ?a)", "?a"));
    rules.push(Rewrite::new("maxu-self", "(maxu ?a ?a)", "?a"));
    rules.push(Rewrite::new("minu-zero", "(minu ?a 0)", "0"));
    rules.push(Rewrite::new("maxu-zero", "(maxu ?a 0)", "?a"));
    rules.push(Rewrite::new("eq-self", "(== ?a ?a)", "1"));

    rules
}
