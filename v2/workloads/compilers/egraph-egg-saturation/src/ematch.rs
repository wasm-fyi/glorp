//! Compiled E-matching bytecode VM (egg `Machine`-style) and Rewrite Rule abstractions.

use crate::egraph::EGraph;
use crate::lang::{tokenize, Children, ENode, Op};
use crate::union_find::Id;
use smallvec::SmallVec;

pub type VarId = u8;
pub type Reg = u8;

#[derive(Debug, Clone)]
pub enum PatNode {
    Var(VarId),
    Const(u32),
    App(Op, SmallVec<[usize; 3]>),
}

#[derive(Debug, Clone)]
pub struct Pattern {
    pub nodes: Vec<PatNode>,
    pub var_names: Vec<String>,
}

impl Pattern {
    pub fn parse(s: &str) -> Self {
        let tokens = tokenize(s);
        let mut pos = 0usize;
        let mut pat = Pattern {
            nodes: Vec::new(),
            var_names: Vec::new(),
        };
        let _ = pat.parse_rec(&tokens, &mut pos);
        pat
    }

    fn intern_var(&mut self, name: &str) -> VarId {
        if let Some(i) = self.var_names.iter().position(|n| n == name) {
            return i as VarId;
        }
        let id = self.var_names.len() as VarId;
        self.var_names.push(name.to_string());
        id
    }

    pub fn lookup_var(&self, name: &str) -> Option<VarId> {
        self.var_names
            .iter()
            .position(|n| n == name)
            .map(|i| i as VarId)
    }

    fn parse_rec(&mut self, tokens: &[&str], pos: &mut usize) -> usize {
        let tok = tokens[*pos];
        *pos += 1;
        if tok == "(" {
            let op_tok = tokens[*pos];
            *pos += 1;
            let op = Op::from_str(op_tok).expect("unknown op in pattern");
            let mut kids: SmallVec<[usize; 3]> = SmallVec::new();
            while *pos < tokens.len() && tokens[*pos] != ")" {
                let idx = self.parse_rec(tokens, pos);
                kids.push(idx);
            }
            if *pos < tokens.len() && tokens[*pos] == ")" {
                *pos += 1;
            }
            debug_assert_eq!(kids.len(), op.arity());
            let id = self.nodes.len();
            self.nodes.push(PatNode::App(op, kids));
            id
        } else if let Some(vname) = tok.strip_prefix('?') {
            let vid = self.intern_var(vname);
            let id = self.nodes.len();
            self.nodes.push(PatNode::Var(vid));
            id
        } else {
            let val = if let Some(hex) = tok.strip_prefix("0x") {
                u32::from_str_radix(hex, 16).expect("hex lit")
            } else if let Some(neg) = tok.strip_prefix('-') {
                0u32.wrapping_sub(neg.parse::<u32>().expect("neg lit"))
            } else {
                tok.parse::<u32>().expect("u32 lit")
            };
            let id = self.nodes.len();
            self.nodes.push(PatNode::Const(val));
            id
        }
    }

    pub fn root(&self) -> usize {
        self.nodes.len() - 1
    }

    /// Instantiates this pattern into `egraph` given a substitution mapping var_name -> Id.
    pub fn instantiate(&self, egraph: &mut EGraph, subst: &Subst, var_map: &[VarId]) -> Id {
        let mut built: SmallVec<[Id; 16]> = SmallVec::with_capacity(self.nodes.len());
        for node in &self.nodes {
            let id = match node {
                PatNode::Var(vid) => subst.get(var_map[*vid as usize]),
                PatNode::Const(c) => egraph.add(ENode::constant(*c)),
                PatNode::App(op, kids) => {
                    let mut c: Children = Children::new();
                    for &k in kids {
                        c.push(built[k]);
                    }
                    egraph.add(ENode::with_children(*op, 0, c))
                }
            };
            built.push(id);
        }
        *built.last().unwrap()
    }
}

/// Compact substitution storing up to 8 pattern variable bindings inline.
#[derive(Debug, Clone)]
pub struct Subst {
    pub bindings: SmallVec<[Id; 8]>,
}

impl Subst {
    #[inline]
    pub fn get(&self, var: VarId) -> Id {
        self.bindings[var as usize]
    }
}

/// Bytecode instructions for the compiled E-matching abstract machine.
#[derive(Debug, Clone)]
pub enum Instr {
    /// Match e-nodes of `op` in register `reg`, binding children into `out_start..out_start+arity`.
    Bind {
        op: Op,
        arity: u8,
        reg: Reg,
        out_start: Reg,
    },
    /// Verify that register `reg` contains constant `val`.
    MatchConst { reg: Reg, val: u32 },
    /// Verify `regs[i] == regs[j]` (non-linear pattern constraint).
    Compare { i: Reg, j: Reg },
    /// Emit a complete substitution from the mapped variable registers.
    Yield { var_regs: SmallVec<[Reg; 8]> },
}

#[derive(Debug, Clone)]
pub struct Program {
    pub instructions: Vec<Instr>,
    pub num_regs: usize,
    pub root_op: Option<Op>,
}

impl Program {
    pub fn compile(pat: &Pattern) -> Self {
        let mut instructions = Vec::new();
        let mut next_reg: Reg = 1; // reg 0 holds root e-class
        let mut var_to_reg: Vec<Option<Reg>> = vec![None; pat.var_names.len()];

        // BFS/queue compilation of pattern tree into bytecode instructions.
        let mut queue: Vec<(usize, Reg)> = Vec::new();
        queue.push((pat.root(), 0));
        let mut qhead = 0;

        let root_op = match &pat.nodes[pat.root()] {
            PatNode::App(op, _) => Some(*op),
            _ => None,
        };

        while qhead < queue.len() {
            let (node_idx, reg) = queue[qhead];
            qhead += 1;
            match &pat.nodes[node_idx] {
                PatNode::Var(vid) => {
                    if let Some(prev) = var_to_reg[*vid as usize] {
                        instructions.push(Instr::Compare { i: prev, j: reg });
                    } else {
                        var_to_reg[*vid as usize] = Some(reg);
                    }
                }
                PatNode::Const(val) => {
                    instructions.push(Instr::MatchConst { reg, val: *val });
                }
                PatNode::App(op, kids) => {
                    let out_start = next_reg;
                    next_reg += kids.len() as Reg;
                    instructions.push(Instr::Bind {
                        op: *op,
                        arity: kids.len() as u8,
                        reg,
                        out_start,
                    });
                    for (k_i, &child_idx) in kids.iter().enumerate() {
                        queue.push((child_idx, out_start + k_i as Reg));
                    }
                }
            }
        }

        let mut var_regs: SmallVec<[Reg; 8]> = SmallVec::new();
        for r in var_to_reg {
            var_regs.push(r.expect("unbound pattern var"));
        }
        instructions.push(Instr::Yield { var_regs });

        Program {
            instructions,
            num_regs: next_reg as usize,
            root_op,
        }
    }

    pub fn run(&self, egraph: &EGraph, root_class: Id, out: &mut Vec<(Id, Subst)>, limit: usize) {
        if out.len() >= limit {
            return;
        }
        let mut regs: SmallVec<[Id; 16]> = smallvec::smallvec![Id(0); self.num_regs];
        regs[0] = root_class;
        self.exec(egraph, 0, &mut regs, root_class, out, limit);
    }

    fn exec(
        &self,
        egraph: &EGraph,
        pc: usize,
        regs: &mut [Id],
        root_class: Id,
        out: &mut Vec<(Id, Subst)>,
        limit: usize,
    ) {
        if out.len() >= limit {
            return;
        }
        match &self.instructions[pc] {
            Instr::Bind {
                op,
                arity,
                reg,
                out_start,
            } => {
                let cid = regs[*reg as usize];
                if let Some(cls) = egraph.classes.get(&cid) {
                    let base = *out_start as usize;
                    for node in &cls.nodes {
                        if node.op == *op && node.children.len() == *arity as usize {
                            for (i, &c) in node.children.iter().enumerate() {
                                regs[base + i] = c;
                            }
                            self.exec(egraph, pc + 1, regs, root_class, out, limit);
                            if out.len() >= limit {
                                return;
                            }
                        }
                    }
                }
            }
            Instr::MatchConst { reg, val } => {
                let cid = regs[*reg as usize];
                if let Some(cls) = egraph.classes.get(&cid) {
                    if cls.data.constant == Some(*val) {
                        self.exec(egraph, pc + 1, regs, root_class, out, limit);
                    }
                }
            }
            Instr::Compare { i, j } => {
                if regs[*i as usize] == regs[*j as usize] {
                    self.exec(egraph, pc + 1, regs, root_class, out, limit);
                }
            }
            Instr::Yield { var_regs } => {
                let mut bindings: SmallVec<[Id; 8]> = SmallVec::with_capacity(var_regs.len());
                for &r in var_regs {
                    bindings.push(regs[r as usize]);
                }
                out.push((root_class, Subst { bindings }));
            }
        }
    }
}

/// Dynamic applier interface (dispatched via trait object -> exercises Wasm 2.0 `reference-types`).
pub trait Applier {
    fn apply_one(&self, egraph: &mut EGraph, eclass: Id, subst: &Subst) -> bool;
}

pub struct PatternApplier {
    pub rhs: Pattern,
    pub var_map: SmallVec<[VarId; 8]>,
}

impl PatternApplier {
    pub fn new(lhs: &Pattern, rhs_str: &str) -> Self {
        let rhs = Pattern::parse(rhs_str);
        let mut var_map = SmallVec::new();
        for name in &rhs.var_names {
            let vid = lhs
                .lookup_var(name)
                .expect("RHS variable must appear in LHS pattern");
            var_map.push(vid);
        }
        Self { rhs, var_map }
    }
}

impl Applier for PatternApplier {
    fn apply_one(&self, egraph: &mut EGraph, eclass: Id, subst: &Subst) -> bool {
        let new_id = self.rhs.instantiate(egraph, subst, &self.var_map);
        egraph.union(eclass, new_id)
    }
}

/// Conditional applier that guards a pattern rewrite with a predicate over `EGraph` & `Subst`.
pub struct CondApplier<F>
where
    F: Fn(&EGraph, &Subst) -> bool,
{
    pub inner: PatternApplier,
    pub cond: F,
}

impl<F> Applier for CondApplier<F>
where
    F: Fn(&EGraph, &Subst) -> bool,
{
    fn apply_one(&self, egraph: &mut EGraph, eclass: Id, subst: &Subst) -> bool {
        if (self.cond)(egraph, subst) {
            self.inner.apply_one(egraph, eclass, subst)
        } else {
            false
        }
    }
}

/// Dynamic functional applier for computed strength reductions (e.g., mul-by-pow2 -> shl).
pub struct FnApplier<F>
where
    F: Fn(&mut EGraph, Id, &Subst) -> bool,
{
    pub func: F,
}

impl<F> Applier for FnApplier<F>
where
    F: Fn(&mut EGraph, Id, &Subst) -> bool,
{
    fn apply_one(&self, egraph: &mut EGraph, eclass: Id, subst: &Subst) -> bool {
        (self.func)(egraph, eclass, subst)
    }
}

pub struct Rewrite {
    pub name: &'static str,
    pub lhs: Pattern,
    pub program: Program,
    pub applier: Box<dyn Applier>,
    pub match_limit: usize,
    pub ban_until: usize,
    pub ban_length: usize,
}

impl Rewrite {
    pub fn new(name: &'static str, lhs_str: &str, rhs_str: &str) -> Self {
        let lhs = Pattern::parse(lhs_str);
        let program = Program::compile(&lhs);
        let applier = Box::new(PatternApplier::new(&lhs, rhs_str));
        Self {
            name,
            lhs,
            program,
            applier,
            match_limit: 512,
            ban_until: 0,
            ban_length: 1,
        }
    }

    pub fn conditional<F>(name: &'static str, lhs_str: &str, rhs_str: &str, cond: F) -> Self
    where
        F: Fn(&EGraph, &Subst) -> bool + 'static,
    {
        let lhs = Pattern::parse(lhs_str);
        let program = Program::compile(&lhs);
        let inner = PatternApplier::new(&lhs, rhs_str);
        let applier = Box::new(CondApplier { inner, cond });
        Self {
            name,
            lhs,
            program,
            applier,
            match_limit: 512,
            ban_until: 0,
            ban_length: 1,
        }
    }

    pub fn dynamic<F>(name: &'static str, lhs_str: &str, func: F) -> Self
    where
        F: Fn(&mut EGraph, Id, &Subst) -> bool + 'static,
    {
        let lhs = Pattern::parse(lhs_str);
        let program = Program::compile(&lhs);
        let applier = Box::new(FnApplier { func });
        Self {
            name,
            lhs,
            program,
            applier,
            match_limit: 512,
            ban_until: 0,
            ban_length: 1,
        }
    }

    pub fn search(&self, egraph: &EGraph, class_ids: &[Id], limit: usize) -> Vec<(Id, Subst)> {
        let mut matches = Vec::new();
        for &cid in class_ids {
            if let Some(root_op) = self.program.root_op {
                if let Some(cls) = egraph.classes.get(&cid) {
                    if !cls.nodes.iter().any(|n| n.op == root_op) {
                        continue;
                    }
                }
            }
            self.program.run(egraph, cid, &mut matches, limit);
            if matches.len() >= limit {
                break;
            }
        }
        matches
    }
}
