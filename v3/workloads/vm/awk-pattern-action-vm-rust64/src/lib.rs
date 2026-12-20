#![no_std]

extern crate alloc;

mod alloc_bump;
mod corpus;
mod value;
mod vm;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::corpus::{build_access_log_program, generate_log_records};
use crate::vm::{AwkVm, Op};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let mut prog = build_access_log_program();
    // Fix exact jump target for second ForInNext in END rule and append summary emit
    if let Some(end_rule) = prog.rules.last_mut() {
        // Indices: 10=ForInInit(1), 11=ForInNext(3, 22), 12..20 body, 21=Jump(11), 22=summary
        end_rule.action[11] = Op::ForInNext(3, 22);
        end_rule.action.push(Op::PushConst(crate::value::AwkVal::Str(alloc::string::String::from("TOT="))));
        end_rule.action.push(Op::LoadVar(0));
        end_rule.action.push(Op::Concat);
        end_rule.action.push(Op::PushConst(crate::value::AwkVal::Str(alloc::string::String::from(";ERR="))));
        end_rule.action.push(Op::Concat);
        end_rule.action.push(Op::LoadVar(1));
        end_rule.action.push(Op::Concat);
        end_rule.action.push(Op::PushConst(crate::value::AwkVal::Str(alloc::string::String::from(";BURST="))));
        end_rule.action.push(Op::Concat);
        end_rule.action.push(Op::LoadVar(2));
        end_rule.action.push(Op::Concat);
        end_rule.action.push(Op::EmitTop);
    }

    let mut digest_acc: u64 = 14695981039346656037;
    for round in 0..6usize {
        let lines = generate_log_records(round);
        let mut vm = AwkVm::new(6, 3, &prog);
        vm.run(&prog, &lines);

        if vm.nr != lines.len() || vm.output.is_empty() {
            return 0xDEAD_0001;
        }
        let h = xxh3_64(vm.output.as_bytes());
        digest_acc ^= h.wrapping_add(vm.nr as u64);
        digest_acc = digest_acc.wrapping_mul(1099511628211);
    }

    digest_acc
}
