use alloc::vec::Vec;

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum CmpOp {
    Lt,
    Le,
    Eq,
    Ge,
    Gt,
}

#[derive(Clone, Debug)]
pub enum ArithExpr {
    Var(usize),
    Const(i64),
    Add(usize, i64),     // var + const
    AddVars(usize, usize), // var + var
    Sub(usize, usize),   // var - var
    Half(usize),         // var / 2 (when var >= 0 => 0 <= res <= var)
}

#[derive(Clone, Debug)]
pub struct BranchCond {
    pub lhs: usize,
    pub op: CmpOp,
    pub rhs_var: Option<usize>,
    pub rhs_const: i64,
}

#[derive(Clone, Debug)]
pub enum Stmt {
    /// Let v = expr (with liquid refinement variable kappa_id if inferred)
    Let {
        var: usize,
        expr: ArithExpr,
        kappa: Option<usize>,
    },
    /// Assert array access arr[idx] where 0 <= idx < len_var
    ArrayAccess {
        idx_var: usize,
        len_var: usize,
        is_write: bool,
    },
    /// Assert slice arr[lo..hi] where 0 <= lo <= hi <= len_var
    SliceCheck {
        lo_var: usize,
        hi_var: usize,
        len_var: usize,
    },
    /// Conditional branch refining path condition
    If {
        cond: BranchCond,
        then_branch: Vec<Stmt>,
        else_branch: Vec<Stmt>,
    },
    /// Loop `for idx in lo..hi` with inductive invariant kappa
    ForLoop {
        idx_var: usize,
        lo_var: usize,
        hi_var: usize,
        inv_kappa: usize,
        body: Vec<Stmt>,
    },
}

#[derive(Clone, Debug)]
pub struct KernelIR {
    pub name_tag: u32,
    pub nvars: usize,
    pub nkappas: usize,
    /// Preconditions on function parameters: (var, op, rhs_var_opt, rhs_const)
    pub preconds: Vec<BranchCond>,
    pub body: Vec<Stmt>,
    pub expected_safe: bool,
}

/// Builds 6 realistic array-indexing IR kernels (5 safe + 1 intentionally unsafe OOB)
pub fn build_ir_suite() -> Vec<KernelIR> {
    let mut suite = Vec::new();

    // Kernel 0: Safe array scan & neighbor read: if i + 1 < len => a[i], a[i + 1]
    // Vars: 0=len, 1=zero, 2=i, 3=next_i, 4=guard_ok
    suite.push(KernelIR {
        name_tag: 0x5C4E_0001,
        nvars: 5,
        nkappas: 2,
        preconds: alloc::vec![
            BranchCond { lhs: 0, op: CmpOp::Ge, rhs_var: None, rhs_const: 0 }, // len >= 0
            BranchCond { lhs: 1, op: CmpOp::Eq, rhs_var: None, rhs_const: 0 }, // zero == 0
        ],
        body: alloc::vec![
            Stmt::ForLoop {
                idx_var: 2,
                lo_var: 1,
                hi_var: 0,
                inv_kappa: 0,
                body: alloc::vec![
                    Stmt::ArrayAccess { idx_var: 2, len_var: 0, is_write: false },
                    Stmt::Let { var: 3, expr: ArithExpr::Add(2, 1), kappa: Some(1) },
                    Stmt::If {
                        cond: BranchCond { lhs: 3, op: CmpOp::Lt, rhs_var: Some(0), rhs_const: 0 },
                        then_branch: alloc::vec![
                            Stmt::ArrayAccess { idx_var: 3, len_var: 0, is_write: true },
                        ],
                        else_branch: alloc::vec![],
                    },
                ],
            }
        ],
        expected_safe: true,
    });

    // Kernel 1: Binary search midpoint & slice split:
    // lo >= 0, lo < hi, hi <= len => mid = lo + (hi - lo)/2 satisfies 0 <= mid < len
    // Vars: 0=len, 1=lo, 2=hi, 3=diff, 4=half, 5=mid
    suite.push(KernelIR {
        name_tag: 0xB15E_0002,
        nvars: 6,
        nkappas: 3,
        preconds: alloc::vec![
            BranchCond { lhs: 0, op: CmpOp::Ge, rhs_var: None, rhs_const: 1 },
            BranchCond { lhs: 1, op: CmpOp::Ge, rhs_var: None, rhs_const: 0 },
            BranchCond { lhs: 2, op: CmpOp::Le, rhs_var: Some(0), rhs_const: 0 },
        ],
        body: alloc::vec![
            Stmt::If {
                cond: BranchCond { lhs: 1, op: CmpOp::Lt, rhs_var: Some(2), rhs_const: 0 },
                then_branch: alloc::vec![
                    Stmt::SliceCheck { lo_var: 1, hi_var: 2, len_var: 0 },
                    Stmt::Let { var: 3, expr: ArithExpr::Sub(2, 1), kappa: Some(0) },
                    Stmt::Let { var: 4, expr: ArithExpr::Half(3), kappa: Some(1) },
                    Stmt::Let { var: 5, expr: ArithExpr::AddVars(1, 4), kappa: Some(2) },
                    Stmt::ArrayAccess { idx_var: 5, len_var: 0, is_write: false },
                ],
                else_branch: alloc::vec![],
            }
        ],
        expected_safe: true,
    });

    // Kernel 2: Ring-buffer / clamped offset write:
    // if 0 <= idx && idx < cap: write buf[idx]; if idx >= 1: read buf[idx - 1]
    // Vars: 0=cap, 1=idx, 2=prev
    suite.push(KernelIR {
        name_tag: 0x8196_0003,
        nvars: 3,
        nkappas: 1,
        preconds: alloc::vec![
            BranchCond { lhs: 0, op: CmpOp::Ge, rhs_var: None, rhs_const: 0 },
        ],
        body: alloc::vec![
            Stmt::If {
                cond: BranchCond { lhs: 1, op: CmpOp::Ge, rhs_var: None, rhs_const: 0 },
                then_branch: alloc::vec![
                    Stmt::If {
                        cond: BranchCond { lhs: 1, op: CmpOp::Lt, rhs_var: Some(0), rhs_const: 0 },
                        then_branch: alloc::vec![
                            Stmt::ArrayAccess { idx_var: 1, len_var: 0, is_write: true },
                            Stmt::If {
                                cond: BranchCond { lhs: 1, op: CmpOp::Ge, rhs_var: None, rhs_const: 1 },
                                then_branch: alloc::vec![
                                    Stmt::Let { var: 2, expr: ArithExpr::Add(1, -1), kappa: Some(0) },
                                    Stmt::ArrayAccess { idx_var: 2, len_var: 0, is_write: false },
                                ],
                                else_branch: alloc::vec![],
                            }
                        ],
                        else_branch: alloc::vec![],
                    }
                ],
                else_branch: alloc::vec![],
            }
        ],
        expected_safe: true,
    });

    // Kernel 3: Nested two-pointer partition loop (merge/quicksort partition):
    // 0 <= lo <= i < j <= hi <= len => a[i], a[j - 1], slice a[lo..hi]
    // Vars: 0=len, 1=lo, 2=hi, 3=i, 4=j, 5=jm1
    suite.push(KernelIR {
        name_tag: 0x9A87_0004,
        nvars: 6,
        nkappas: 2,
        preconds: alloc::vec![
            BranchCond { lhs: 1, op: CmpOp::Ge, rhs_var: None, rhs_const: 0 },
            BranchCond { lhs: 2, op: CmpOp::Le, rhs_var: Some(0), rhs_const: 0 },
            BranchCond { lhs: 1, op: CmpOp::Le, rhs_var: Some(2), rhs_const: 0 },
        ],
        body: alloc::vec![
            Stmt::SliceCheck { lo_var: 1, hi_var: 2, len_var: 0 },
            Stmt::ForLoop {
                idx_var: 3,
                lo_var: 1,
                hi_var: 2,
                inv_kappa: 0,
                body: alloc::vec![
                    Stmt::ArrayAccess { idx_var: 3, len_var: 0, is_write: false },
                    Stmt::If {
                        cond: BranchCond { lhs: 4, op: CmpOp::Gt, rhs_var: Some(3), rhs_const: 0 },
                        then_branch: alloc::vec![
                            Stmt::If {
                                cond: BranchCond { lhs: 4, op: CmpOp::Le, rhs_var: Some(2), rhs_const: 0 },
                                then_branch: alloc::vec![
                                    Stmt::Let { var: 5, expr: ArithExpr::Add(4, -1), kappa: Some(1) },
                                    Stmt::ArrayAccess { idx_var: 5, len_var: 0, is_write: true },
                                ],
                                else_branch: alloc::vec![],
                            }
                        ],
                        else_branch: alloc::vec![],
                    }
                ],
            }
        ],
        expected_safe: true,
    });

    // Kernel 4: Unsafe off-by-one bug! Accesses a[i + 1] inside `for i in 0..len` WITHOUT checking `i + 1 < len`.
    // Vars: 0=len, 1=zero, 2=i, 3=next_i
    suite.push(KernelIR {
        name_tag: 0xDEAD_0005,
        nvars: 4,
        nkappas: 2,
        preconds: alloc::vec![
            BranchCond { lhs: 0, op: CmpOp::Ge, rhs_var: None, rhs_const: 1 },
            BranchCond { lhs: 1, op: CmpOp::Eq, rhs_var: None, rhs_const: 0 },
        ],
        body: alloc::vec![
            Stmt::ForLoop {
                idx_var: 2,
                lo_var: 1,
                hi_var: 0,
                inv_kappa: 0,
                body: alloc::vec![
                    Stmt::Let { var: 3, expr: ArithExpr::Add(2, 1), kappa: Some(1) },
                    Stmt::ArrayAccess { idx_var: 3, len_var: 0, is_write: false },
                ],
            }
        ],
        expected_safe: false,
    });

    suite
}
