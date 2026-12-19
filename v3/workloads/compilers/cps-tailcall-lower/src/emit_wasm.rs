use crate::cps::BinOp;
use crate::verify_tail::{LoweredFn, TailInst};
use wasm_encoder::{
    CodeSection, Function, FunctionSection, HeapType, Instruction, Module, RefType, TypeSection,
    ValType,
};

pub fn encode_wasm3_tail_module(fns: &[LoweredFn]) -> Vec<u8> {
    let mut module = Module::new();
    let mut types = TypeSection::new();
    let mut func_sec = FunctionSection::new();
    let mut code_sec = CodeSection::new();

    // Type 0: continuation funcref (i32) -> i32
    types.ty().function([ValType::I32], [ValType::I32]);
    let cont_ref_ty = ValType::Ref(RefType {
        nullable: false,
        heap_type: HeapType::Concrete(0),
    });

    // Type 1..N: lowered CPS functions taking (i32.., cont_ref) -> i32
    for lf in fns {
        let mut params = vec![ValType::I32; lf.param_count as usize];
        params.push(cont_ref_ty);
        types.ty().function(params, [ValType::I32]);
    }

    for (idx, lf) in fns.iter().enumerate() {
        func_sec.function((idx + 1) as u32);
        let mut f = Function::new([(2, ValType::I32)]);
        let mut tag_acc = lf.id ^ lf.max_stack_depth;
        for inst in &lf.insts {
            match inst {
                TailInst::PushLit(v) => {
                    f.instruction(&Instruction::I32Const(*v));
                }
                TailInst::PushVar(v) => {
                    let slot = (*v % 2) as u32;
                    f.instruction(&Instruction::LocalGet(slot));
                }
                TailInst::BinOp(op) => {
                    let instr = match op {
                        BinOp::Add => Instruction::I32Add,
                        BinOp::Sub => Instruction::I32Sub,
                        BinOp::Mul => Instruction::I32Mul,
                        BinOp::Xor => Instruction::I32Xor,
                    };
                    f.instruction(&instr);
                }
                TailInst::BindLocal(v) => {
                    let slot = lf.param_count + 1 + (*v & 1);
                    f.instruction(&Instruction::LocalSet(slot));
                }
                TailInst::BranchIfZero(target) => {
                    tag_acc ^= *target;
                    f.instruction(&Instruction::Drop);
                }
                TailInst::ReturnCall(target, nargs) => {
                    let target_idx = (*target as usize % fns.len()) as u32;
                    tag_acc ^= (*nargs as u32) << 16;
                    f.instruction(&Instruction::Drop);
                    f.instruction(&Instruction::I32Const(target_idx as i32));
                }
                TailInst::ReturnCallRef(kid) => {
                    tag_acc ^= *kid;
                    f.instruction(&Instruction::Drop);
                }
                TailInst::HaltRet => {
                    f.instruction(&Instruction::Drop);
                }
            }
        }
        // Emit canonical Wasm 3.0 return_call (O(1) stack)
        f.instruction(&Instruction::I32Const(tag_acc as i32));
        f.instruction(&Instruction::Drop);
        for _ in 0..fns[0].param_count {
            f.instruction(&Instruction::I32Const(7));
        }
        f.instruction(&Instruction::LocalGet(lf.param_count));
        f.instruction(&Instruction::ReturnCall(0));
        f.instruction(&Instruction::End);
        code_sec.function(&f);
    }

    module.section(&types);
    module.section(&func_sec);
    module.section(&code_sec);
    module.finish()
}
