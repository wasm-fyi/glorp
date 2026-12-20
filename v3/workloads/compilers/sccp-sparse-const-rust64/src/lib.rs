#![no_std]

extern crate alloc;

mod alloc_bump;
mod ir;
mod sccp;

use alloc::vec;
use core::panic::PanicInfo;
use ir::{generate_ssa_program, LatticeVal, SsaOp, SsaProgram, Terminator};
use sccp::run_sccp;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline(always)]
fn fnv1a(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

fn verify_kat_diamond_dead_branch() -> bool {
    // Classic Wegman-Zadeck dead-branch phi test:
    // B0: x=1, y=2, cond=(x<y), br cond, B1, B2
    // B1: z1=42; jmp B3
    // B2: z2=param0 (Bottom!); jmp B3
    // B3: z=phi(B1:z1, B2:z2); res=z+8; ret res
    let mut prog = SsaProgram::new(4);
    let x = prog.add_inst(0, SsaOp::Const(1));
    let y = prog.add_inst(0, SsaOp::Const(2));
    let cond = prog.add_inst(0, SsaOp::Lt(x, y));
    prog.set_term(0, Terminator::Branch { cond, t_bb: 1, f_bb: 2 });

    let z1 = prog.add_inst(1, SsaOp::Const(42));
    prog.set_term(1, Terminator::Jump(3));

    let p0 = prog.add_inst(2, SsaOp::Param(0));
    prog.set_term(2, Terminator::Jump(3));

    let z = prog.add_inst(3, SsaOp::Phi(vec![(1, z1), (2, p0)]));
    let c8 = prog.add_inst(3, SsaOp::Const(8));
    let res = prog.add_inst(3, SsaOp::Add(z, c8));
    prog.set_term(3, Terminator::Ret(res));
    prog.finalize_graph();

    let s = run_sccp(&prog);
    // B2 must be unreachable, and res must fold optimistically to Const(50)!
    !s.reachable_blocks.contains(2)
        && s.reachable_blocks.contains(1)
        && s.reachable_blocks.contains(3)
        && s.lattice[z] == LatticeVal::Const(42)
        && s.lattice[res] == LatticeVal::Const(50)
}

fn verify_kat_optimistic_loop() -> bool {
    // Loop where induction variable i lowers to Bottom while loop-invariant k stays Const(10)
    // B0: i0=0, k0=10, c1=1, c10=10; jmp B1
    // B1: i=phi(B0:i0, B2:i1); k=phi(B0:k0, B2:k1); cond=(k==c10); br cond, B2, B3
    // B2: i1=i+c1; k1=k; jmp B1
    // B3: out=k+c10; ret out
    let mut prog = SsaProgram::new(4);
    let i0 = prog.add_inst(0, SsaOp::Const(0));
    let k0 = prog.add_inst(0, SsaOp::Const(10));
    let c1 = prog.add_inst(0, SsaOp::Const(1));
    let c10 = prog.add_inst(0, SsaOp::Const(10));
    let p0 = prog.add_inst(0, SsaOp::Param(0));
    prog.set_term(0, Terminator::Jump(1));

    // Pre-allocate loop phis and backedge vars
    let i_phi = prog.add_inst(1, SsaOp::Phi(vec![]));
    let k_phi = prog.add_inst(1, SsaOp::Phi(vec![]));
    let cond = prog.add_inst(1, SsaOp::Eq(k_phi, c10));
    // Note: loop exit depends on p0 vs k in B2, or we branch on (i < p0) while k stays constant
    let loop_cond = prog.add_inst(1, SsaOp::Lt(i_phi, p0));
    let both = prog.add_inst(1, SsaOp::And(cond, loop_cond));
    prog.set_term(1, Terminator::Branch { cond: both, t_bb: 2, f_bb: 3 });

    let i1 = prog.add_inst(2, SsaOp::Add(i_phi, c1));
    let k1 = prog.add_inst(2, SsaOp::Add(k_phi, i0));
    prog.set_term(2, Terminator::Jump(1));

    prog.insts[i_phi].op = SsaOp::Phi(vec![(0, i0), (2, i1)]);
    prog.insts[k_phi].op = SsaOp::Phi(vec![(0, k0), (2, k1)]);

    let out = prog.add_inst(3, SsaOp::Add(k_phi, c10));
    prog.set_term(3, Terminator::Ret(out));
    prog.finalize_graph();

    let s = run_sccp(&prog);
    s.lattice[i_phi] == LatticeVal::Bottom
        && s.lattice[k_phi] == LatticeVal::Const(10)
        && s.lattice[out] == LatticeVal::Const(20)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    if !verify_kat_diamond_dead_branch() {
        return 0xDEAD_0001;
    }
    if !verify_kat_optimistic_loop() {
        return 0xDEAD_0002;
    }

    let mut acc: u64 = 14695981039346656037;
    for trial in 0..24u64 {
        let stages = 8 + ((trial as usize * 3) % 16);
        let prog = generate_ssa_program(stages, 0x2026_0999 + trial * 1009);
        let res = run_sccp(&prog);

        acc = fnv1a(acc, res.const_count as u64);
        acc = fnv1a(acc, res.bottom_count as u64);
        acc = fnv1a(acc, res.top_count as u64);
        acc = fnv1a(acc, res.reachable_block_count as u64);
        acc = fnv1a(acc, res.reachable_edge_count as u64);

        for (id, &lv) in res.lattice.iter().enumerate() {
            let enc = match lv {
                LatticeVal::Top => 0u64,
                LatticeVal::Bottom => 1u64,
                LatticeVal::Const(v) => 0x1000_0000 ^ (v as u64),
            };
            acc = fnv1a(acc, ((id as u64) << 32) ^ enc);
        }
    }

    acc
}
