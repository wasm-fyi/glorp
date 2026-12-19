use crate::belt::{BeltDrop, BeltMeta, MillBelt, MEM_SIZE};

#[derive(Clone, Copy)]
pub enum ExuOp {
    Nop,
    Con(i64),
    Add(usize, usize),
    Sub(usize, usize),
    Mul(usize, usize),
    Xor(usize, usize),
    CmpLt(usize, usize),
    /// Speculative Pick: if b_cond != 0 (and not NaR), take b_true, else b_false.
    Pick(usize, usize, usize),
    /// Rescue: if b_src is NaR or None, replace with fallback constant `imm` and mark Valid!
    Rescue(usize, i64),
}

#[derive(Clone, Copy)]
pub enum FlowOp {
    Nop,
    /// Speculative Load: mem[b_idx + imm]; if out-of-bounds (>= 256), returns NaR instead of trapping!
    Load(usize, i32),
    Store(usize, usize, i32),
    Spill(usize, usize),
    Fill(usize),
    ScratchSt(usize, usize),
    ScratchLd(usize),
    BrTrue(usize, usize),
    Br(usize),
    Call(usize, usize), // target_pc, arg_belt_pos
    Retn(usize),        // return value belt_pos
    Halt,
}

#[derive(Clone, Copy)]
pub struct SplitBundle {
    pub exu: ExuOp,
    pub flow: FlowOp,
}

pub struct MillCpu {
    pub belt: MillBelt,
    pub pc: usize,
    pub halted: bool,
    pub bundles_exec: u64,
    pub calls_exec: u64,
}

impl MillCpu {
    pub fn new() -> Self {
        Self {
            belt: MillBelt::new(),
            pc: 0,
            halted: false,
            bundles_exec: 0,
            calls_exec: 0,
        }
    }

    /// Execute one split-stream EBB bundle (Exu side + Flow side decode against pre-bundle belt).
    pub fn step(&mut self, ebb: &[SplitBundle]) {
        if self.halted || self.pc >= ebb.len() {
            self.halted = true;
            return;
        }
        let b = ebb[self.pc];
        self.bundles_exec += 1;

        let mut drops: [BeltDrop; 2] = [BeltDrop::default(); 2];
        let mut ndrops = 0usize;

        // 1. Decode Exu stream against current belt snapshot
        match b.exu {
            ExuOp::Nop => {}
            ExuOp::Con(c) => {
                drops[ndrops] = BeltDrop { val: c, tag: BeltMeta::VALID.bits() };
                ndrops += 1;
            }
            ExuOp::Add(a, c) => {
                let (va, ta) = self.belt.get(a);
                let (vc, tc) = self.belt.get(c);
                let tag = ta | tc;
                drops[ndrops] = BeltDrop {
                    val: if tag == 0 { va.wrapping_add(vc) } else { 0 },
                    tag,
                };
                ndrops += 1;
            }
            ExuOp::Sub(a, c) => {
                let (va, ta) = self.belt.get(a);
                let (vc, tc) = self.belt.get(c);
                let tag = ta | tc;
                drops[ndrops] = BeltDrop {
                    val: if tag == 0 { va.wrapping_sub(vc) } else { 0 },
                    tag,
                };
                ndrops += 1;
            }
            ExuOp::Mul(a, c) => {
                let (va, ta) = self.belt.get(a);
                let (vc, tc) = self.belt.get(c);
                let tag = ta | tc;
                drops[ndrops] = BeltDrop {
                    val: if tag == 0 { va.wrapping_mul(vc) } else { 0 },
                    tag,
                };
                ndrops += 1;
            }
            ExuOp::Xor(a, c) => {
                let (va, ta) = self.belt.get(a);
                let (vc, tc) = self.belt.get(c);
                let tag = ta | tc;
                drops[ndrops] = BeltDrop {
                    val: if tag == 0 { va ^ vc } else { 0 },
                    tag,
                };
                ndrops += 1;
            }
            ExuOp::CmpLt(a, c) => {
                let (va, ta) = self.belt.get(a);
                let (vc, tc) = self.belt.get(c);
                let tag = ta | tc;
                drops[ndrops] = BeltDrop {
                    val: if tag == 0 && va < vc { 1 } else { 0 },
                    tag,
                };
                ndrops += 1;
            }
            ExuOp::Pick(cond, t_pos, f_pos) => {
                let (vc, tc) = self.belt.get(cond);
                let (vt, tt) = self.belt.get(t_pos);
                let (vf, tf) = self.belt.get(f_pos);
                let use_t = tc == 0 && vc != 0;
                drops[ndrops] = if use_t {
                    BeltDrop { val: vt, tag: tt }
                } else {
                    BeltDrop { val: vf, tag: tf }
                };
                ndrops += 1;
            }
            ExuOp::Rescue(src, fallback) => {
                let (vs, ts) = self.belt.get(src);
                if ts != BeltMeta::VALID.bits() {
                    self.belt.nar_rescued += 1;
                    drops[ndrops] = BeltDrop { val: fallback, tag: BeltMeta::VALID.bits() };
                } else {
                    drops[ndrops] = BeltDrop { val: vs, tag: BeltMeta::VALID.bits() };
                }
                ndrops += 1;
            }
        }

        // 2. Decode Flow stream
        let mut next_pc = self.pc + 1;
        let mut commit = true;

        match b.flow {
            FlowOp::Nop => {}
            FlowOp::Load(base, disp) => {
                let (vb, tb) = self.belt.get(base);
                let idx = vb.wrapping_add(disp as i64);
                if tb != 0 || idx < 0 || (idx as usize) >= 256 {
                    // Speculative NaR generation on out-of-bounds address!
                    self.belt.nar_generated += 1;
                    drops[ndrops] = BeltDrop { val: 0, tag: BeltMeta::NAR.bits() };
                } else {
                    let v = self.belt.mem[(idx as usize) & ((MEM_SIZE / 8) - 1)];
                    drops[ndrops] = BeltDrop { val: v, tag: BeltMeta::VALID.bits() };
                }
                ndrops += 1;
            }
            FlowOp::Store(base, val_pos, disp) => {
                let (vb, tb) = self.belt.get(base);
                let (vv, tv) = self.belt.get(val_pos);
                let idx = vb.wrapping_add(disp as i64);
                if tb == 0 && tv == 0 && idx >= 0 && (idx as usize) < (MEM_SIZE / 8) {
                    self.belt.mem[idx as usize] = vv;
                }
            }
            FlowOp::Spill(b_pos, slot) => {
                self.belt.spill_slot(b_pos, slot);
            }
            FlowOp::Fill(slot) => {
                drops[ndrops] = self.belt.fill_slot(slot);
                ndrops += 1;
            }
            FlowOp::ScratchSt(off, val_pos) => {
                let (vv, tv) = self.belt.get(val_pos);
                if tv == 0 {
                    self.belt.write_scratch_i64(off, vv);
                }
            }
            FlowOp::ScratchLd(off) => {
                let v = self.belt.read_scratch_i64(off);
                drops[ndrops] = BeltDrop { val: v, tag: BeltMeta::VALID.bits() };
                ndrops += 1;
            }
            FlowOp::BrTrue(cond, target) => {
                let (vc, tc) = self.belt.get(cond);
                if tc == 0 && vc != 0 {
                    next_pc = target;
                }
            }
            FlowOp::Br(target) => {
                next_pc = target;
            }
            FlowOp::Call(target, arg_pos) => {
                let arg = self.belt.get(arg_pos);
                self.belt.commit_drops(&drops[..ndrops]);
                self.belt.push_frame(next_pc);
                self.belt.commit_drops(&[BeltDrop { val: arg.0, tag: arg.1 }]);
                self.calls_exec += 1;
                self.pc = target;
                commit = false;
            }
            FlowOp::Retn(ret_pos) => {
                let (rv, rt) = self.belt.get(ret_pos);
                if let Some(caller_pc) = self.belt.pop_frame(&[BeltDrop { val: rv, tag: rt }]) {
                    self.pc = caller_pc;
                    commit = false;
                } else {
                    self.halted = true;
                }
            }
            FlowOp::Halt => {
                self.halted = true;
            }
        }

        if commit {
            self.belt.commit_drops(&drops[..ndrops]);
            self.pc = next_pc;
        }
    }
}
