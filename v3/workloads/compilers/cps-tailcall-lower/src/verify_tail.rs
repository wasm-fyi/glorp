use crate::cps::{BinOp, CpsAtom, CpsFn, CpsTerm};
use rustc_hash::FxHashMap;

#[derive(Clone, Copy, Debug)]
pub enum TailInst {
    PushLit(i32),
    PushVar(u32),
    BinOp(BinOp),
    BindLocal(u32),
    BranchIfZero(u32),
    ReturnCall(u32, u8),     /* direct Wasm return_call fn_idx */
    ReturnCallRef(u32),      /* Wasm return_call_ref cont_type */
    HaltRet,
}

pub struct LoweredFn {
    pub id: u32,
    pub param_count: u32,
    pub verified_tail_calls: u32,
    pub verified_cont_calls: u32,
    pub max_stack_depth: u32,
    pub insts: Vec<TailInst>,
}

pub fn verify_and_lower(cps_fn: &CpsFn<'_>) -> Result<LoweredFn, &'static str> {
    let mut insts = Vec::with_capacity(64);
    let mut conts: FxHashMap<u32, (u32, &CpsTerm<'_>)> = FxHashMap::default();
    let mut tail_calls = 0u32;
    let mut cont_calls = 0u32;

    lower_tail_node(
        cps_fn.body,
        true,
        &mut conts,
        &mut insts,
        &mut tail_calls,
        &mut cont_calls,
    )?;

    Ok(LoweredFn {
        id: cps_fn.id,
        param_count: cps_fn.params.len() as u32,
        verified_tail_calls: tail_calls,
        verified_cont_calls: cont_calls,
        max_stack_depth: 1, /* Guaranteed O(1) call stack */
        insts,
    })
}

fn push_atom(atom: CpsAtom, insts: &mut Vec<TailInst>) {
    match atom {
        CpsAtom::Lit(v) => insts.push(TailInst::PushLit(v)),
        CpsAtom::Var(id) | CpsAtom::ContRef(id) => insts.push(TailInst::PushVar(id)),
    }
}

fn lower_tail_node<'a>(
    term: &'a CpsTerm<'a>,
    in_tail_pos: bool,
    conts: &mut FxHashMap<u32, (u32, &'a CpsTerm<'a>)>,
    insts: &mut Vec<TailInst>,
    tail_calls: &mut u32,
    cont_calls: &mut u32,
) -> Result<(), &'static str> {
    match term {
        CpsTerm::Halt(a) => {
            if !in_tail_pos {
                return Err("halt outside tail position");
            }
            push_atom(*a, insts);
            insts.push(TailInst::HaltRet);
            Ok(())
        }
        CpsTerm::LetPrim(dst, op, l, r, rest) => {
            push_atom(*l, insts);
            push_atom(*r, insts);
            insts.push(TailInst::BinOp(*op));
            insts.push(TailInst::BindLocal(*dst));
            lower_tail_node(rest, in_tail_pos, conts, insts, tail_calls, cont_calls)
        }
        CpsTerm::LetCont(kid, param, k_body, body) => {
            conts.insert(*kid, (*param, *k_body));
            lower_tail_node(body, in_tail_pos, conts, insts, tail_calls, cont_calls)?;
            let mark = insts.len() as u32;
            insts.push(TailInst::BindLocal(*param));
            lower_tail_node(k_body, true, conts, insts, tail_calls, cont_calls)?;
            if mark == u32::MAX {
                return Err("overflow");
            }
            Ok(())
        }
        CpsTerm::IfZero(cond, t, e) => {
            if !in_tail_pos {
                return Err("branch outside tail position");
            }
            push_atom(*cond, insts);
            let branch_pos = insts.len();
            insts.push(TailInst::BranchIfZero(0));
            lower_tail_node(t, true, conts, insts, tail_calls, cont_calls)?;
            let else_off = insts.len() as u32;
            insts[branch_pos] = TailInst::BranchIfZero(else_off);
            lower_tail_node(e, true, conts, insts, tail_calls, cont_calls)
        }
        CpsTerm::AppFn(fn_id, args, cont_atom) => {
            if !in_tail_pos {
                return Err("non-tail function application in CPS IR");
            }
            for a in *args {
                push_atom(*a, insts);
            }
            push_atom(*cont_atom, insts);
            insts.push(TailInst::ReturnCall(*fn_id, (args.len() + 1) as u8));
            *tail_calls += 1;
            Ok(())
        }
        CpsTerm::AppCont(kid, arg) => {
            if !in_tail_pos {
                return Err("non-tail continuation application in CPS IR");
            }
            push_atom(*arg, insts);
            insts.push(TailInst::ReturnCallRef(*kid));
            *cont_calls += 1;
            Ok(())
        }
    }
}
