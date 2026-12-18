use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

pub type RegId = u32;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AluOp {
    Add,
    Sub,
    Mul,
    Xor,
    And,
    Or,
    Shl,
    Shr,
    CmpLt,
}

#[derive(Clone, Debug)]
pub enum InstKind {
    Move { dst: RegId, src: RegId },
    Const { dst: RegId, imm: i32 },
    Alu { dst: RegId, lhs: RegId, rhs: RegId, op: AluOp },
    Unary { dst: RegId, src: RegId, op: u8 },
    Load { dst: RegId, base: RegId, offset: i16 },
    Store { base: RegId, val: RegId, offset: i16 },
    Call {
        args: SmallVec<[RegId; 4]>,
        ret: Option<RegId>,
        clobbers: u32, // bitmask over physical regs 0..num_phys
    },
    SpillLoad { dst: RegId, slot: u32 },
    SpillStore { slot: u32, src: RegId },
    Branch { cond: RegId, t_bb: u32, f_bb: u32 },
    Jump { target: u32 },
    Ret { val: RegId },
}

impl InstKind {
    pub fn defs(&self, num_phys: usize, out: &mut SmallVec<[RegId; 16]>) {
        out.clear();
        match *self {
            InstKind::Move { dst, .. }
            | InstKind::Const { dst, .. }
            | InstKind::Alu { dst, .. }
            | InstKind::Unary { dst, .. }
            | InstKind::Load { dst, .. }
            | InstKind::SpillLoad { dst, .. } => out.push(dst),
            InstKind::Call { ret, clobbers, .. } => {
                if let Some(r) = ret {
                    out.push(r);
                }
                for p in 0..num_phys {
                    if (clobbers & (1u32 << p)) != 0 {
                        if ret != Some(p as RegId) {
                            out.push(p as RegId);
                        }
                    }
                }
            }
            InstKind::Store { .. }
            | InstKind::SpillStore { .. }
            | InstKind::Branch { .. }
            | InstKind::Jump { .. }
            | InstKind::Ret { .. } => {}
        }
    }

    pub fn uses(&self, out: &mut SmallVec<[RegId; 8]>) {
        out.clear();
        match self {
            InstKind::Move { src, .. }
            | InstKind::Unary { src, .. }
            | InstKind::SpillStore { src, .. } => out.push(*src),
            InstKind::Alu { lhs, rhs, .. } => {
                out.push(*lhs);
                if rhs != lhs {
                    out.push(*rhs);
                }
            }
            InstKind::Load { base, .. } => out.push(*base),
            InstKind::Store { base, val, .. } => {
                out.push(*base);
                if val != base {
                    out.push(*val);
                }
            }
            InstKind::Call { args, .. } => {
                for &a in args.iter() {
                    if !out.contains(&a) {
                        out.push(a);
                    }
                }
            }
            InstKind::Branch { cond, .. } => out.push(*cond),
            InstKind::Ret { val } => out.push(*val),
            InstKind::Const { .. }
            | InstKind::SpillLoad { .. }
            | InstKind::Jump { .. } => {}
        }
    }

    pub fn remap_regs(&mut self, color: &[RegId]) {
        let map = |r: &mut RegId| {
            let idx = *r as usize;
            if idx < color.len() {
                *r = color[idx];
            }
        };
        match self {
            InstKind::Move { dst, src } => {
                map(dst);
                map(src);
            }
            InstKind::Const { dst, .. } => map(dst),
            InstKind::Alu { dst, lhs, rhs, .. } => {
                map(dst);
                map(lhs);
                map(rhs);
            }
            InstKind::Unary { dst, src, .. } => {
                map(dst);
                map(src);
            }
            InstKind::Load { dst, base, .. } => {
                map(dst);
                map(base);
            }
            InstKind::Store { base, val, .. } => {
                map(base);
                map(val);
            }
            InstKind::Call { args, ret, .. } => {
                for a in args.iter_mut() {
                    map(a);
                }
                if let Some(r) = ret {
                    map(r);
                }
            }
            InstKind::SpillLoad { dst, .. } => map(dst),
            InstKind::SpillStore { src, .. } => map(src),
            InstKind::Branch { cond, .. } => map(cond),
            InstKind::Jump { .. } => {}
            InstKind::Ret { val } => map(val),
        }
    }
}

#[derive(Clone, Debug)]
pub struct BasicBlock {
    pub id: u32,
    pub loop_depth: u8,
    pub preds: SmallVec<[u32; 4]>,
    pub succs: SmallVec<[u32; 4]>,
    pub insts: Vec<InstKind>,
}

#[derive(Clone, Debug)]
pub struct ArchSpec {
    pub num_phys: usize,
    pub caller_saved_mask: u32,
    pub callee_saved_mask: u32,
    pub arg_regs: SmallVec<[RegId; 4]>,
    pub ret_reg: RegId,
}

impl ArchSpec {
    pub fn make(num_phys: usize) -> Self {
        let caller_cnt = (num_phys / 2).max(2).min(num_phys - 1);
        let mut caller_saved_mask = 0u32;
        let mut callee_saved_mask = 0u32;
        for r in 0..num_phys {
            if r < caller_cnt {
                caller_saved_mask |= 1u32 << r;
            } else {
                callee_saved_mask |= 1u32 << r;
            }
        }
        let mut arg_regs = SmallVec::new();
        for r in 0..caller_cnt.min(4) {
            arg_regs.push(r as RegId);
        }
        Self {
            num_phys,
            caller_saved_mask,
            callee_saved_mask,
            arg_regs,
            ret_reg: 0,
        }
    }
}

#[derive(Clone, Debug)]
pub struct MachFunc {
    pub id: u32,
    pub arch: ArchSpec,
    pub num_regs: usize, // 0..arch.num_phys are precolored, arch.num_phys..num_regs are virtual
    pub blocks: Vec<BasicBlock>,
    pub cannot_spill: FixedBitSet,
    pub num_spill_slots: u32,
}

impl MachFunc {
    pub fn new(id: u32, arch: ArchSpec, num_blocks: usize) -> Self {
        let num_regs = arch.num_phys;
        let mut blocks = Vec::with_capacity(num_blocks);
        for b in 0..num_blocks {
            blocks.push(BasicBlock {
                id: b as u32,
                loop_depth: 0,
                preds: SmallVec::new(),
                succs: SmallVec::new(),
                insts: Vec::new(),
            });
        }
        Self {
            id,
            arch,
            num_regs,
            blocks,
            cannot_spill: FixedBitSet::with_capacity(num_regs),
            num_spill_slots: 0,
        }
    }

    #[inline]
    pub fn alloc_vreg(&mut self, spillable: bool) -> RegId {
        let id = self.num_regs as RegId;
        self.num_regs += 1;
        self.cannot_spill.grow(self.num_regs);
        if !spillable {
            self.cannot_spill.insert(id as usize);
        }
        id
    }

    pub fn add_edge(&mut self, from: u32, to: u32) {
        if !self.blocks[from as usize].succs.contains(&to) {
            self.blocks[from as usize].succs.push(to);
        }
        if !self.blocks[to as usize].preds.contains(&from) {
            self.blocks[to as usize].preds.push(from);
        }
    }
}

struct Rng(u64);
impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed)
    }
    #[inline]
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }
    #[inline]
    fn next_usize(&mut self, bound: usize) -> usize {
        (self.next_u64() as usize) % bound
    }
    #[inline]
    fn op(&mut self) -> AluOp {
        match self.next_usize(8) {
            0 => AluOp::Add,
            1 => AluOp::Sub,
            2 => AluOp::Mul,
            3 => AluOp::Xor,
            4 => AluOp::And,
            5 => AluOp::Or,
            6 => AluOp::Shl,
            _ => AluOp::Shr,
        }
    }
}

/// Archetype 0: Deep Sethi-Ullman expression tree + diamond CFG + ABI calls
fn build_expr_diamond(id: u32, arch: ArchSpec, width: usize, seed: u64) -> MachFunc {
    let mut rng = Rng::new(seed);
    let mut f = MachFunc::new(id, arch.clone(), 6);
    // Entry(0) -> Left(1), Right(2) -> Join(3) -> Tail(4) -> Exit(5)
    f.add_edge(0, 1);
    f.add_edge(0, 2);
    f.add_edge(1, 3);
    f.add_edge(2, 3);
    f.add_edge(3, 4);
    f.add_edge(4, 5);

    // Move ABI args into virtual temps (tests precolored George coalescing)
    let mut base_regs = Vec::with_capacity(width);
    for (i, &arg_r) in arch.arg_regs.iter().enumerate() {
        let v = f.alloc_vreg(true);
        f.blocks[0].insts.push(InstKind::Move { dst: v, src: arg_r });
        base_regs.push(v);
        if i == 0 {
            // Also materialize extra constants
            let c = f.alloc_vreg(true);
            f.blocks[0].insts.push(InstKind::Const { dst: c, imm: 17 });
            base_regs.push(c);
        }
    }
    while base_regs.len() < width {
        let a = base_regs[rng.next_usize(base_regs.len())];
        let b = base_regs[rng.next_usize(base_regs.len())];
        let v = f.alloc_vreg(true);
        f.blocks[0].insts.push(InstKind::Alu { dst: v, lhs: a, rhs: b, op: rng.op() });
        base_regs.push(v);
    }
    let cond = f.alloc_vreg(true);
    f.blocks[0].insts.push(InstKind::Alu {
        dst: cond,
        lhs: base_regs[0],
        rhs: base_regs[1],
        op: AluOp::CmpLt,
    });
    f.blocks[0].insts.push(InstKind::Branch { cond, t_bb: 1, f_bb: 2 });

    // Shared phi targets at Join(3)
    let phi_a = f.alloc_vreg(true);
    let phi_b = f.alloc_vreg(true);

    // Left arm: heavy expression tree + call in middle (forces callee-saved registers!)
    let mut left_live = base_regs.clone();
    for _ in 0..(width * 2) {
        let a = left_live[rng.next_usize(left_live.len())];
        let b = left_live[rng.next_usize(left_live.len())];
        let v = f.alloc_vreg(true);
        f.blocks[1].insts.push(InstKind::Alu { dst: v, lhs: a, rhs: b, op: rng.op() });
        left_live.push(v);
    }
    // Call site with arg moves
    let mut call_args = SmallVec::new();
    for (idx, &ar) in arch.arg_regs.iter().enumerate() {
        let src = left_live[left_live.len() - 1 - idx];
        f.blocks[1].insts.push(InstKind::Move { dst: ar, src });
        call_args.push(ar);
    }
    f.blocks[1].insts.push(InstKind::Call {
        args: call_args,
        ret: Some(arch.ret_reg),
        clobbers: arch.caller_saved_mask,
    });
    let call_res = f.alloc_vreg(true);
    f.blocks[1].insts.push(InstKind::Move { dst: call_res, src: arch.ret_reg });
    // Fold all base_regs (kept live across the call!) with call_res
    let mut acc = call_res;
    for &r in &base_regs {
        let nxt = f.alloc_vreg(true);
        f.blocks[1].insts.push(InstKind::Alu { dst: nxt, lhs: acc, rhs: r, op: AluOp::Xor });
        acc = nxt;
    }
    f.blocks[1].insts.push(InstKind::Move { dst: phi_a, src: acc });
    f.blocks[1].insts.push(InstKind::Move { dst: phi_b, src: left_live[left_live.len() - 1] });
    f.blocks[1].insts.push(InstKind::Jump { target: 3 });

    // Right arm: loads/stores + move chain
    let mut cur = base_regs[0];
    for (idx, &r) in base_regs.iter().enumerate() {
        let ld = f.alloc_vreg(true);
        f.blocks[2].insts.push(InstKind::Load { dst: ld, base: r, offset: (idx as i16) * 4 });
        let comb = f.alloc_vreg(true);
        f.blocks[2].insts.push(InstKind::Alu { dst: comb, lhs: cur, rhs: ld, op: AluOp::Add });
        cur = comb;
    }
    f.blocks[2].insts.push(InstKind::Store { base: base_regs[1], val: cur, offset: 8 });
    f.blocks[2].insts.push(InstKind::Move { dst: phi_a, src: cur });
    f.blocks[2].insts.push(InstKind::Move { dst: phi_b, src: base_regs[width - 1] });
    f.blocks[2].insts.push(InstKind::Jump { target: 3 });

    // Join(3) -> Tail(4) -> Exit(5)
    let j1 = f.alloc_vreg(true);
    f.blocks[3].insts.push(InstKind::Alu { dst: j1, lhs: phi_a, rhs: phi_b, op: AluOp::Add });
    let j2 = f.alloc_vreg(true);
    f.blocks[3].insts.push(InstKind::Alu { dst: j2, lhs: j1, rhs: base_regs[0], op: AluOp::Xor });
    f.blocks[3].insts.push(InstKind::Jump { target: 4 });

    let mut tcur = j2;
    for &r in base_regs.iter().take(width.min(6)) {
        let nxt = f.alloc_vreg(true);
        f.blocks[4].insts.push(InstKind::Alu { dst: nxt, lhs: tcur, rhs: r, op: rng.op() });
        tcur = nxt;
    }
    f.blocks[4].insts.push(InstKind::Move { dst: arch.ret_reg, src: tcur });
    f.blocks[4].insts.push(InstKind::Jump { target: 5 });
    f.blocks[5].insts.push(InstKind::Ret { val: arch.ret_reg });
    f
}

/// Archetype 1: Nested loop kernel with high live-through register pressure (forces spills + loop weighting!)
fn build_nested_loop_kernel(id: u32, arch: ArchSpec, live_vars: usize, seed: u64) -> MachFunc {
    let mut rng = Rng::new(seed);
    let mut f = MachFunc::new(id, arch.clone(), 7);
    // 0(entry) -> 1(outer_hdr) -> 2(inner_hdr) -> 3(inner_body) -> 2(inner_hdr)
    //                             2(inner_hdr) -> 4(outer_latch) -> 1(outer_hdr)
    //             1(outer_hdr) -> 5(epilogue) -> 6(exit)
    f.add_edge(0, 1);
    f.add_edge(1, 2);
    f.add_edge(1, 5);
    f.add_edge(2, 3);
    f.add_edge(2, 4);
    f.add_edge(3, 2);
    f.add_edge(4, 1);
    f.add_edge(5, 6);

    f.blocks[1].loop_depth = 1;
    f.blocks[4].loop_depth = 1;
    f.blocks[2].loop_depth = 2;
    f.blocks[3].loop_depth = 2;

    // Entry initializes outer invariants + loop-carried state
    let outer_i = f.alloc_vreg(true);
    let outer_n = f.alloc_vreg(true);
    let inner_j = f.alloc_vreg(true);
    let inner_m = f.alloc_vreg(true);
    let one = f.alloc_vreg(true);
    f.blocks[0].insts.push(InstKind::Move { dst: outer_n, src: arch.arg_regs[0] });
    f.blocks[0].insts.push(InstKind::Move { dst: inner_m, src: arch.arg_regs[1 % arch.arg_regs.len()] });
    f.blocks[0].insts.push(InstKind::Const { dst: outer_i, imm: 0 });
    f.blocks[0].insts.push(InstKind::Const { dst: one, imm: 1 });

    let mut accs = Vec::with_capacity(live_vars);
    let mut invs = Vec::with_capacity(live_vars);
    for k in 0..live_vars {
        let a = f.alloc_vreg(true);
        let inv = f.alloc_vreg(true);
        f.blocks[0].insts.push(InstKind::Const { dst: a, imm: (k as i32) * 3 + 1 });
        f.blocks[0].insts.push(InstKind::Alu {
            dst: inv,
            lhs: outer_n,
            rhs: a,
            op: AluOp::Xor,
        });
        accs.push(a);
        invs.push(inv);
    }
    f.blocks[0].insts.push(InstKind::Jump { target: 1 });

    // Outer header (1)
    let oc = f.alloc_vreg(true);
    f.blocks[1].insts.push(InstKind::Alu { dst: oc, lhs: outer_i, rhs: outer_n, op: AluOp::CmpLt });
    f.blocks[1].insts.push(InstKind::Const { dst: inner_j, imm: 0 });
    f.blocks[1].insts.push(InstKind::Branch { cond: oc, t_bb: 2, f_bb: 5 });

    // Inner header (2)
    let ic = f.alloc_vreg(true);
    f.blocks[2].insts.push(InstKind::Alu { dst: ic, lhs: inner_j, rhs: inner_m, op: AluOp::CmpLt });
    f.blocks[2].insts.push(InstKind::Branch { cond: ic, t_bb: 3, f_bb: 4 });

    // Inner body (3): stencil-like updates across all live accumulators + SSA phi-like move copies
    let mut next_accs = Vec::with_capacity(live_vars);
    for k in 0..live_vars {
        let prev = accs[k];
        let neighbor = accs[(k + 1) % live_vars];
        let inv = invs[k];
        let t1 = f.alloc_vreg(true);
        let t2 = f.alloc_vreg(true);
        f.blocks[3].insts.push(InstKind::Alu { dst: t1, lhs: prev, rhs: neighbor, op: rng.op() });
        f.blocks[3].insts.push(InstKind::Alu { dst: t2, lhs: t1, rhs: inv, op: AluOp::Add });
        next_accs.push(t2);
    }
    // Parallel copy back into accs (classic out-of-SSA move cluster!)
    for k in 0..live_vars {
        f.blocks[3].insts.push(InstKind::Move { dst: accs[k], src: next_accs[k] });
    }
    let j_next = f.alloc_vreg(true);
    f.blocks[3].insts.push(InstKind::Alu { dst: j_next, lhs: inner_j, rhs: one, op: AluOp::Add });
    f.blocks[3].insts.push(InstKind::Move { dst: inner_j, src: j_next });
    f.blocks[3].insts.push(InstKind::Jump { target: 2 });

    // Outer latch (4): rotate accumulators + call every outer iteration
    let mut call_args = SmallVec::new();
    for (idx, &ar) in arch.arg_regs.iter().enumerate() {
        f.blocks[4].insts.push(InstKind::Move { dst: ar, src: accs[idx % live_vars] });
        call_args.push(ar);
    }
    f.blocks[4].insts.push(InstKind::Call {
        args: call_args,
        ret: Some(arch.ret_reg),
        clobbers: arch.caller_saved_mask,
    });
    let mix = f.alloc_vreg(true);
    f.blocks[4].insts.push(InstKind::Move { dst: mix, src: arch.ret_reg });
    let upd0 = f.alloc_vreg(true);
    f.blocks[4].insts.push(InstKind::Alu { dst: upd0, lhs: accs[0], rhs: mix, op: AluOp::Xor });
    f.blocks[4].insts.push(InstKind::Move { dst: accs[0], src: upd0 });

    let i_next = f.alloc_vreg(true);
    f.blocks[4].insts.push(InstKind::Alu { dst: i_next, lhs: outer_i, rhs: one, op: AluOp::Add });
    f.blocks[4].insts.push(InstKind::Move { dst: outer_i, src: i_next });
    f.blocks[4].insts.push(InstKind::Jump { target: 1 });

    // Epilogue (5): reduce all accs & invs into return register
    let mut res = accs[0];
    for k in 1..live_vars {
        let nxt = f.alloc_vreg(true);
        f.blocks[5].insts.push(InstKind::Alu { dst: nxt, lhs: res, rhs: accs[k], op: AluOp::Add });
        let nxt2 = f.alloc_vreg(true);
        f.blocks[5].insts.push(InstKind::Alu { dst: nxt2, lhs: nxt, rhs: invs[k], op: AluOp::Xor });
        res = nxt2;
    }
    f.blocks[5].insts.push(InstKind::Move { dst: arch.ret_reg, src: res });
    f.blocks[5].insts.push(InstKind::Jump { target: 6 });
    f.blocks[6].insts.push(InstKind::Ret { val: arch.ret_reg });
    f
}

/// Archetype 2: Move-heavy SSA phi-deconstruction state machine (stresses Briggs/George coalescing & freeze)
fn build_coalesce_state_machine(id: u32, arch: ArchSpec, lanes: usize, seed: u64) -> MachFunc {
    let mut rng = Rng::new(seed);
    let mut f = MachFunc::new(id, arch.clone(), 8);
    // 0 -> 1(dispatch) -> {2, 3, 4} -> 5(merge) -> 1(dispatch) or 6(done) -> 7(ret)
    f.add_edge(0, 1);
    f.add_edge(1, 2);
    f.add_edge(1, 3);
    f.add_edge(2, 5);
    f.add_edge(3, 4);
    f.add_edge(3, 5);
    f.add_edge(4, 5);
    f.add_edge(5, 1);
    f.add_edge(5, 6);
    f.add_edge(6, 7);

    for b in 1..=5 {
        f.blocks[b].loop_depth = 1;
    }

    let mut state = Vec::with_capacity(lanes);
    for l in 0..lanes {
        let v = f.alloc_vreg(true);
        if l < arch.arg_regs.len() {
            f.blocks[0].insts.push(InstKind::Move { dst: v, src: arch.arg_regs[l] });
        } else {
            f.blocks[0].insts.push(InstKind::Const { dst: v, imm: (l as i32) * 11 + 5 });
        }
        state.push(v);
    }
    f.blocks[0].insts.push(InstKind::Jump { target: 1 });

    // Dispatch (1): copy chains before branching
    let mut snap = Vec::with_capacity(lanes);
    for &s in &state {
        let c = f.alloc_vreg(true);
        f.blocks[1].insts.push(InstKind::Move { dst: c, src: s });
        snap.push(c);
    }
    let cond1 = f.alloc_vreg(true);
    f.blocks[1].insts.push(InstKind::Alu { dst: cond1, lhs: snap[0], rhs: snap[1], op: AluOp::CmpLt });
    f.blocks[1].insts.push(InstKind::Branch { cond: cond1, t_bb: 2, f_bb: 3 });

    // Arm 2: cyclic permutation via moves + ALU
    let mut next2 = Vec::with_capacity(lanes);
    for l in 0..lanes {
        let t = f.alloc_vreg(true);
        f.blocks[2].insts.push(InstKind::Alu {
            dst: t,
            lhs: snap[l],
            rhs: snap[(l + 2) % lanes],
            op: rng.op(),
        });
        next2.push(t);
    }
    for l in 0..lanes {
        f.blocks[2].insts.push(InstKind::Move { dst: state[(l + 1) % lanes], src: next2[l] });
    }
    f.blocks[2].insts.push(InstKind::Jump { target: 5 });

    // Arm 3: branch to 4 or 5
    let cond2 = f.alloc_vreg(true);
    f.blocks[3].insts.push(InstKind::Alu {
        dst: cond2,
        lhs: snap[lanes - 1],
        rhs: snap[0],
        op: AluOp::CmpLt,
    });
    for l in 0..lanes {
        let t = f.alloc_vreg(true);
        f.blocks[3].insts.push(InstKind::Unary { dst: t, src: snap[l], op: (l & 3) as u8 });
        f.blocks[3].insts.push(InstKind::Move { dst: state[l], src: t });
    }
    f.blocks[3].insts.push(InstKind::Branch { cond: cond2, t_bb: 4, f_bb: 5 });

    // Arm 4: store/load + cross-moves
    for l in 0..lanes {
        let ld = f.alloc_vreg(true);
        f.blocks[4].insts.push(InstKind::Load { dst: ld, base: state[l], offset: (l as i16) * 8 });
        let m = f.alloc_vreg(true);
        f.blocks[4].insts.push(InstKind::Alu { dst: m, lhs: ld, rhs: state[(l + 1) % lanes], op: AluOp::Xor });
        f.blocks[4].insts.push(InstKind::Move { dst: state[l], src: m });
    }
    f.blocks[4].insts.push(InstKind::Jump { target: 5 });

    // Merge (5)
    let done_c = f.alloc_vreg(true);
    f.blocks[5].insts.push(InstKind::Alu {
        dst: done_c,
        lhs: state[0],
        rhs: state[lanes - 1],
        op: AluOp::CmpLt,
    });
    f.blocks[5].insts.push(InstKind::Branch { cond: done_c, t_bb: 1, f_bb: 6 });

    // Epilogue (6) -> Exit (7)
    let mut acc = state[0];
    for l in 1..lanes {
        let nxt = f.alloc_vreg(true);
        f.blocks[6].insts.push(InstKind::Alu { dst: nxt, lhs: acc, rhs: state[l], op: AluOp::Add });
        acc = nxt;
    }
    f.blocks[6].insts.push(InstKind::Move { dst: arch.ret_reg, src: acc });
    f.blocks[6].insts.push(InstKind::Jump { target: 7 });
    f.blocks[7].insts.push(InstKind::Ret { val: arch.ret_reg });
    f
}

pub fn generate_suite() -> Vec<MachFunc> {
    let mut suite = Vec::with_capacity(18);
    let arches = [ArchSpec::make(6), ArchSpec::make(8), ArchSpec::make(12)];
    let mut fid = 0u32;

    for (ai, arch) in arches.iter().enumerate() {
        let base_seed = 0xC010_0000_0000_2026u64 ^ ((ai as u64 + 1) * 0x9E37_79B9);
        // 2 diamond functions (medium & high pressure)
        suite.push(build_expr_diamond(fid, arch.clone(), 8 + ai * 3, base_seed + 1));
        fid += 1;
        suite.push(build_expr_diamond(fid, arch.clone(), 16 + ai * 4, base_seed + 2));
        fid += 1;
        // 2 nested loop kernels (moderate & extreme spill pressure)
        suite.push(build_nested_loop_kernel(fid, arch.clone(), 6 + ai * 2, base_seed + 3));
        fid += 1;
        suite.push(build_nested_loop_kernel(fid, arch.clone(), 12 + ai * 3, base_seed + 4));
        fid += 1;
        // 2 move-heavy state machines
        suite.push(build_coalesce_state_machine(fid, arch.clone(), 7 + ai * 2, base_seed + 5));
        fid += 1;
        suite.push(build_coalesce_state_machine(fid, arch.clone(), 13 + ai * 3, base_seed + 6));
        fid += 1;
    }
    suite
}
