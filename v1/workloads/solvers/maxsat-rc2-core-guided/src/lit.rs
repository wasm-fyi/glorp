use alloc::vec::Vec;
use smallvec::SmallVec;

pub type Var = u32;

/// Compact signed Boolean literal: `pos(v) = 2*v`, `neg(v) = 2*v + 1`.
#[derive(Copy, Clone, Eq, PartialEq, Ord, PartialOrd, Hash)]
pub struct Lit(pub u32);

impl Lit {
    #[inline]
    pub const fn pos(var: Var) -> Self {
        Lit(var << 1)
    }

    #[inline]
    pub const fn neg(var: Var) -> Self {
        Lit((var << 1) | 1)
    }

    #[inline]
    pub const fn from_var(var: Var, negated: bool) -> Self {
        Lit((var << 1) | (negated as u32))
    }

    #[inline]
    pub const fn var(self) -> Var {
        self.0 >> 1
    }

    #[inline]
    pub const fn is_neg(self) -> bool {
        (self.0 & 1) != 0
    }

    #[inline]
    pub const fn not(self) -> Self {
        Lit(self.0 ^ 1)
    }

    #[inline]
    pub const fn idx(self) -> usize {
        self.0 as usize
    }
}

/// Three-valued logic for partial assignments.
#[derive(Copy, Clone, Eq, PartialEq)]
#[repr(u8)]
pub enum LBool {
    Undef = 0,
    True = 1,
    False = 2,
}

impl LBool {
    #[inline]
    pub const fn negate(self) -> Self {
        match self {
            LBool::Undef => LBool::Undef,
            LBool::True => LBool::False,
            LBool::False => LBool::True,
        }
    }
}

/// A weighted soft clause in a Weighted Partial MaxSAT (WCNF) instance.
#[derive(Clone)]
pub struct SoftClause {
    pub lits: SmallVec<[Lit; 4]>,
    pub weight: u64,
}

/// Complete Weighted Partial MaxSAT instance.
pub struct WcnfInstance {
    pub num_vars: u32,
    pub hard_clauses: Vec<SmallVec<[Lit; 4]>>,
    pub soft_clauses: Vec<SoftClause>,
    /// Optional flag for small instances that also undergo exhaustive brute-force optimality check.
    pub check_bruteforce: bool,
}

impl WcnfInstance {
    pub fn new(num_vars: u32, check_bruteforce: bool) -> Self {
        Self {
            num_vars,
            hard_clauses: Vec::new(),
            soft_clauses: Vec::new(),
            check_bruteforce,
        }
    }

    pub fn add_hard(&mut self, lits: &[Lit]) {
        let mut sv = SmallVec::new();
        sv.extend_from_slice(lits);
        self.hard_clauses.push(sv);
    }

    pub fn add_soft(&mut self, lits: &[Lit], weight: u64) {
        if weight == 0 {
            return;
        }
        let mut sv = SmallVec::new();
        sv.extend_from_slice(lits);
        self.soft_clauses.push(SoftClause { lits: sv, weight });
    }
}
