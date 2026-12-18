use alloc::vec;
use alloc::vec::Vec;
use petgraph::graph::DiGraph;

pub type SsaId = usize;
pub type BlockId = usize;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum LatticeVal {
    Top,
    Const(i64),
    Bottom,
}

impl LatticeVal {
    pub fn meet(self, other: Self) -> Self {
        match (self, other) {
            (LatticeVal::Top, x) | (x, LatticeVal::Top) => x,
            (LatticeVal::Bottom, _) | (_, LatticeVal::Bottom) => LatticeVal::Bottom,
            (LatticeVal::Const(a), LatticeVal::Const(b)) => {
                if a == b {
                    LatticeVal::Const(a)
                } else {
                    LatticeVal::Bottom
                }
            }
        }
    }
}

#[derive(Clone)]
pub enum SsaOp {
    Const(i64),
    Param(#[allow(dead_code)] u8),
    Phi(Vec<(BlockId, SsaId)>),
    Add(SsaId, SsaId),
    Sub(SsaId, SsaId),
    Mul(SsaId, SsaId),
    Div(SsaId, SsaId),
    And(SsaId, SsaId),
    Or(SsaId, SsaId),
    Xor(SsaId, SsaId),
    Shl(SsaId, SsaId),
    Eq(SsaId, SsaId),
    Lt(SsaId, SsaId),
    Sle(SsaId, SsaId),
}

#[derive(Clone, Copy)]
pub enum Terminator {
    Jump(BlockId),
    Branch { cond: SsaId, t_bb: BlockId, f_bb: BlockId },
    Ret(SsaId),
}

#[derive(Clone)]
pub struct SsaInst {
    pub block: BlockId,
    pub op: SsaOp,
}

#[derive(Clone)]
pub struct BasicBlock {
    pub insts: Vec<SsaId>,
    pub term: Terminator,
}

pub struct SsaProgram {
    pub cfg: DiGraph<(), ()>,
    pub blocks: Vec<BasicBlock>,
    pub insts: Vec<SsaInst>,
    pub users: Vec<Vec<SsaId>>,
    pub term_users: Vec<Vec<BlockId>>,
}

impl SsaProgram {
    pub fn new(num_blocks: usize) -> Self {
        let mut cfg = DiGraph::with_capacity(num_blocks, num_blocks * 2);
        let mut blocks = Vec::with_capacity(num_blocks);
        for _ in 0..num_blocks {
            cfg.add_node(());
            blocks.push(BasicBlock {
                insts: Vec::new(),
                term: Terminator::Ret(0),
            });
        }
        Self {
            cfg,
            blocks,
            insts: Vec::new(),
            users: Vec::new(),
            term_users: Vec::new(),
        }
    }

    pub fn add_inst(&mut self, block: BlockId, op: SsaOp) -> SsaId {
        let id = self.insts.len();
        self.insts.push(SsaInst { block, op });
        self.users.push(Vec::new());
        self.term_users.push(Vec::new());
        self.blocks[block].insts.push(id);
        id
    }

    pub fn set_term(&mut self, block: BlockId, term: Terminator) {
        self.blocks[block].term = term;
    }

    pub fn finalize_graph(&mut self) {
        for u in &mut self.users {
            u.clear();
        }
        for tu in &mut self.term_users {
            tu.clear();
        }
        self.cfg.clear_edges();

        for (id, inst) in self.insts.iter().enumerate() {
            match &inst.op {
                SsaOp::Const(_) | SsaOp::Param(_) => {}
                SsaOp::Phi(inc) => {
                    for &(_, v) in inc {
                        self.users[v].push(id);
                    }
                }
                SsaOp::Add(a, b)
                | SsaOp::Sub(a, b)
                | SsaOp::Mul(a, b)
                | SsaOp::Div(a, b)
                | SsaOp::And(a, b)
                | SsaOp::Or(a, b)
                | SsaOp::Xor(a, b)
                | SsaOp::Shl(a, b)
                | SsaOp::Eq(a, b)
                | SsaOp::Lt(a, b)
                | SsaOp::Sle(a, b) => {
                    self.users[*a].push(id);
                    if *b != *a {
                        self.users[*b].push(id);
                    }
                }
            }
        }

        for (bb_id, blk) in self.blocks.iter().enumerate() {
            let n_from = petgraph::graph::NodeIndex::new(bb_id);
            match blk.term {
                Terminator::Jump(t) => {
                    self.cfg.add_edge(n_from, petgraph::graph::NodeIndex::new(t), ());
                }
                Terminator::Branch { cond, t_bb, f_bb } => {
                    self.term_users[cond].push(bb_id);
                    self.cfg.add_edge(n_from, petgraph::graph::NodeIndex::new(t_bb), ());
                    if f_bb != t_bb {
                        self.cfg.add_edge(n_from, petgraph::graph::NodeIndex::new(f_bb), ());
                    }
                }
                Terminator::Ret(v) => {
                    self.term_users[v].push(bb_id);
                }
            }
        }
    }
}

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

pub fn generate_ssa_program(num_stages: usize, seed: u64) -> SsaProgram {
    // Each stage creates a 4-block diamond + optional loop backedge:
    // header -> (true_bb, false_bb) -> merge
    // Plus entry block (0) and exit block (last).
    let num_blocks = 2 + num_stages * 4;
    let mut prog = SsaProgram::new(num_blocks);
    let mut rng = seed ^ 0x517c_c1b7_2722_0a95;

    let c0 = prog.add_inst(0, SsaOp::Const(0));
    let c1 = prog.add_inst(0, SsaOp::Const(1));
    let c7 = prog.add_inst(0, SsaOp::Const(7));
    let p0 = prog.add_inst(0, SsaOp::Param(0));
    let p1 = prog.add_inst(0, SsaOp::Param(1));
    prog.set_term(0, Terminator::Jump(1));

    let mut cur_const = c7;
    let mut cur_dyn = p0;

    for st in 0..num_stages {
        let hdr = 1 + st * 4;
        let t_bb = hdr + 1;
        let f_bb = hdr + 2;
        let mrg = hdr + 3;
        let next_bb = if st + 1 < num_stages { hdr + 4 } else { num_blocks - 1 };

        let r = splitmix64(&mut rng);
        // Header chooses constant branch ~60% of the time, dynamic branch ~40% of the time
        let use_const_cond = (r % 5) < 3;
        let cond = if use_const_cond {
            let rhs = prog.add_inst(hdr, SsaOp::Const((r & 31) as i64));
            let cmp = if (r & 2) == 0 {
                prog.add_inst(hdr, SsaOp::Lt(cur_const, rhs))
            } else {
                prog.add_inst(hdr, SsaOp::Sle(cur_const, rhs))
            };
            if (r & 1) == 0 {
                prog.add_inst(hdr, SsaOp::Eq(cmp, c1))
            } else {
                prog.add_inst(hdr, SsaOp::Eq(cmp, c0))
            }
        } else {
            let masked = prog.add_inst(hdr, SsaOp::And(cur_dyn, c1));
            prog.add_inst(hdr, SsaOp::Eq(masked, c0))
        };
        prog.set_term(hdr, Terminator::Branch { cond, t_bb, f_bb });

        // True branch: pure constant arithmetic or loop-invariant step
        let k_t = prog.add_inst(t_bb, SsaOp::Const(((r >> 8) & 15) as i64 + 1));
        let v_t = match (r >> 12) % 6 {
            0 => prog.add_inst(t_bb, SsaOp::Add(cur_const, k_t)),
            1 => prog.add_inst(t_bb, SsaOp::Xor(cur_const, k_t)),
            2 => prog.add_inst(t_bb, SsaOp::Mul(cur_const, c1)),
            3 => prog.add_inst(t_bb, SsaOp::Div(cur_const, k_t)),
            4 => prog.add_inst(t_bb, SsaOp::Shl(cur_const, c1)),
            _ => prog.add_inst(t_bb, SsaOp::Sub(cur_const, k_t)),
        };
        let d_t = prog.add_inst(t_bb, SsaOp::Add(cur_dyn, k_t));
        prog.set_term(t_bb, Terminator::Jump(mrg));

        // False branch: sometimes contains Param (Bottom) that SCCP proves unreachable when cond is constant!
        let v_f = if (r >> 16) & 1 == 0 {
            prog.add_inst(f_bb, SsaOp::Add(p1, k_t))
        } else {
            prog.add_inst(f_bb, SsaOp::Or(cur_const, c7))
        };
        let d_f = prog.add_inst(f_bb, SsaOp::Xor(cur_dyn, p1));
        prog.set_term(f_bb, Terminator::Jump(mrg));

        // Merge block: phi nodes merging t_bb and f_bb
        let phi_c = prog.add_inst(mrg, SsaOp::Phi(vec![(t_bb, v_t), (f_bb, v_f)]));
        let phi_d = prog.add_inst(mrg, SsaOp::Phi(vec![(t_bb, d_t), (f_bb, d_f)]));
        let folded_step = prog.add_inst(mrg, SsaOp::Add(phi_c, c1));

        // Every 4th stage adds a guarded backedge loop from merge -> next_bb or hdr
        if st > 0 && st % 4 == 0 {
            let loop_cond = prog.add_inst(mrg, SsaOp::Lt(phi_d, c0));
            prog.set_term(mrg, Terminator::Branch { cond: loop_cond, t_bb: hdr, f_bb: next_bb });
        } else {
            prog.set_term(mrg, Terminator::Jump(next_bb));
        }

        cur_const = folded_step;
        cur_dyn = phi_d;
    }

    let exit_bb = num_blocks - 1;
    let final_sum = prog.add_inst(exit_bb, SsaOp::Add(cur_const, cur_dyn));
    prog.set_term(exit_bb, Terminator::Ret(final_sum));

    prog.finalize_graph();
    prog
}
