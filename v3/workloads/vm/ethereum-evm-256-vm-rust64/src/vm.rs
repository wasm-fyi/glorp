extern crate alloc;

use alloc::vec::Vec;
use crate::gas::*;
use crate::memory::EvmMemory;
use crate::opcodes::*;
use crate::state::{derive_create2_address, keccak256, Address, LogEntry, WorldState};
use crate::u256::U256;

const STACK_LIMIT: usize = 1024;
const MAX_DEPTH: usize = 16;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ExecStatus {
    Success,
    Reverted,
    OutOfGas,
    StackOverflow,
    StackUnderflow,
    InvalidJump,
    WriteProtection,
    InvalidOpcode,
    MemoryLimit,
}

pub struct ExecResult {
    pub status: ExecStatus,
    pub gas_used: u64,
    pub return_data: Vec<u8>,
    pub opcodes_executed: u64,
}

pub struct CallFrame<'a> {
    pub caller: Address,
    #[allow(dead_code)]
    pub code_addr: Address,
    pub storage_addr: Address,
    pub value: U256,
    pub calldata: &'a [u8],
    pub code: &'a [u8],
    pub gas_limit: u64,
    pub is_static: bool,
    pub depth: usize,
}

fn build_jumpdest_bitmap(code: &[u8]) -> Vec<bool> {
    let mut valid = Vec::with_capacity(code.len());
    valid.resize(code.len(), false);
    let mut pc = 0usize;
    while pc < code.len() {
        let op = code[pc];
        if op == OP_JUMPDEST {
            valid[pc] = true;
            pc += 1;
        } else if (OP_PUSH1..=OP_PUSH32).contains(&op) {
            let push_bytes = (op - OP_PUSH1 + 1) as usize;
            pc += 1 + push_bytes;
        } else {
            pc += 1;
        }
    }
    valid
}

#[inline]
fn pop1(stk: &mut Vec<U256>) -> Result<U256, ExecStatus> {
    stk.pop().ok_or(ExecStatus::StackUnderflow)
}

#[inline]
fn push1(stk: &mut Vec<U256>, v: U256) -> Result<(), ExecStatus> {
    if stk.len() >= STACK_LIMIT {
        return Err(ExecStatus::StackOverflow);
    }
    stk.push(v);
    Ok(())
}

#[inline]
fn addr_to_u256(a: &Address) -> U256 {
    let mut b = [0u8; 32];
    b[12..32].copy_from_slice(a);
    U256::from_be_bytes(&b)
}

#[inline]
fn u256_to_addr(v: &U256) -> Address {
    let b = v.to_be_bytes();
    let mut a = [0u8; 20];
    a.copy_from_slice(&b[12..32]);
    a
}

pub fn execute_frame(state: &mut WorldState, frame: &CallFrame) -> ExecResult {
    let mut stack: Vec<U256> = Vec::with_capacity(64);
    let mut mem = EvmMemory::new();
    let mut ret_data: Vec<u8> = Vec::new();
    let jumpdests = build_jumpdest_bitmap(frame.code);

    let mut gas_left = frame.gas_limit;
    let mut pc = 0usize;
    let mut opcodes_executed: u64 = 0;

    macro_rules! charge {
        ($amt:expr) => {{
            let c: u64 = $amt;
            if gas_left < c {
                return ExecResult {
                    status: ExecStatus::OutOfGas,
                    gas_used: frame.gas_limit,
                    return_data: Vec::new(),
                    opcodes_executed,
                };
            }
            gas_left -= c;
        }};
    }

    while pc < frame.code.len() {
        let op = frame.code[pc];
        opcodes_executed += 1;

        match op {
            OP_STOP => {
                return ExecResult {
                    status: ExecStatus::Success,
                    gas_used: frame.gas_limit - gas_left,
                    return_data: Vec::new(),
                    opcodes_executed,
                };
            }
            OP_ADD | OP_SUB | OP_LT | OP_GT | OP_SLT | OP_SGT | OP_EQ | OP_AND | OP_OR
            | OP_XOR | OP_BYTE | OP_SHL | OP_SHR | OP_SAR => {
                charge!(G_VERYLOW);
                let a = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let b = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let res = match op {
                    OP_ADD => a.wrapping_add(&b),
                    OP_SUB => a.wrapping_sub(&b),
                    OP_LT => U256::from_u64(if a.cmp_u(&b) == core::cmp::Ordering::Less { 1 } else { 0 }),
                    OP_GT => U256::from_u64(if a.cmp_u(&b) == core::cmp::Ordering::Greater { 1 } else { 0 }),
                    OP_SLT => U256::from_u64(if a.slt(&b) { 1 } else { 0 }),
                    OP_SGT => U256::from_u64(if a.sgt(&b) { 1 } else { 0 }),
                    OP_EQ => U256::from_u64(if a == b { 1 } else { 0 }),
                    OP_AND => a.bitand(&b),
                    OP_OR => a.bitor(&b),
                    OP_XOR => a.bitxor(&b),
                    OP_BYTE => b.byte_at(&a),
                    OP_SHL => {
                        let sh = a.as_usize_sat().min(256) as u32;
                        b.shl(sh)
                    }
                    OP_SHR => {
                        let sh = a.as_usize_sat().min(256) as u32;
                        b.shr(sh)
                    }
                    OP_SAR => {
                        let sh = a.as_usize_sat().min(256) as u32;
                        b.sar(sh)
                    }
                    _ => U256::ZERO,
                };
                if let Err(s) = push1(&mut stack, res) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_ISZERO | OP_NOT => {
                charge!(G_VERYLOW);
                let a = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let res = if op == OP_ISZERO {
                    U256::from_u64(if a.is_zero() { 1 } else { 0 })
                } else {
                    a.bitnot()
                };
                if let Err(s) = push1(&mut stack, res) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_MUL | OP_DIV | OP_SDIV | OP_MOD | OP_SMOD | OP_SIGNEXTEND => {
                charge!(G_LOW);
                let a = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let b = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let res = match op {
                    OP_MUL => a.wrapping_mul(&b),
                    OP_DIV => a.div_rem(&b).0,
                    OP_SDIV => a.sdiv(&b),
                    OP_MOD => a.div_rem(&b).1,
                    OP_SMOD => a.smod(&b),
                    OP_SIGNEXTEND => b.signextend(&a),
                    _ => U256::ZERO,
                };
                if let Err(s) = push1(&mut stack, res) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_ADDMOD | OP_MULMOD => {
                charge!(G_MID);
                let a = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let b = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let m = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let res = if op == OP_ADDMOD { a.addmod(&b, &m) } else { a.mulmod(&b, &m) };
                if let Err(s) = push1(&mut stack, res) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_EXP => {
                let base = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let exp = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                charge!(G_EXP_BASE + G_EXP_BYTE * exp.byte_len());
                if let Err(s) = push1(&mut stack, base.exp(&exp)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_KECCAK256 => {
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                charge!(G_KECCAK256 + G_KECCAK256_WORD * word_count(size));
                let (slice, mgas) = match mem.read_slice(off, size) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                let digest = keccak256(slice);
                if let Err(s) = push1(&mut stack, U256::from_be_bytes(&digest)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_ADDRESS => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, addr_to_u256(&frame.storage_addr)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_BALANCE => {
                let a_u = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let addr = u256_to_addr(&a_u);
                let warm = state.touch_addr(addr);
                charge!(if warm { G_BALANCE_WARM } else { G_BALANCE_COLD });
                let bal = state.get_balance(&addr);
                if let Err(s) = push1(&mut stack, bal) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_CALLER => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, addr_to_u256(&frame.caller)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_CALLVALUE => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, frame.value) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_CALLDATALOAD => {
                charge!(G_VERYLOW);
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let mut buf = [0u8; 32];
                if off < frame.calldata.len() {
                    let avail = (frame.calldata.len() - off).min(32);
                    buf[..avail].copy_from_slice(&frame.calldata[off..off + avail]);
                }
                if let Err(s) = push1(&mut stack, U256::from_be_bytes(&buf)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_CALLDATASIZE => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(frame.calldata.len() as u64)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_CALLDATACOPY | OP_CODECOPY | OP_RETURNDATACOPY => {
                let dst = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let src_off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                charge!(G_VERYLOW + copy_gas(size));
                let src_slice = match op {
                    OP_CALLDATACOPY => frame.calldata,
                    OP_CODECOPY => frame.code,
                    _ => ret_data.as_slice(),
                };
                let mgas = match mem.write_padded_copy(dst, src_slice, src_off, size) {
                    Ok(g) => g,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                pc += 1;
            }
            OP_CODESIZE => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(frame.code.len() as u64)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_RETURNDATASIZE => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(ret_data.len() as u64)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_POP => {
                charge!(G_BASE);
                if let Err(s) = pop1(&mut stack) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_MLOAD => {
                charge!(G_VERYLOW);
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let (val, mgas) = match mem.load32(off) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                if let Err(s) = push1(&mut stack, val) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_MSTORE => {
                charge!(G_VERYLOW);
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let val = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let mgas = match mem.store32(off, &val) {
                    Ok(g) => g,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                pc += 1;
            }
            OP_MSTORE8 => {
                charge!(G_VERYLOW);
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let val = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let mgas = match mem.store8(off, (val.0[0] & 0xff) as u8) {
                    Ok(g) => g,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                pc += 1;
            }
            OP_MCOPY => {
                let dst = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let src = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                charge!(G_VERYLOW + copy_gas(size));
                let mgas = match mem.mcopy(dst, src, size) {
                    Ok(g) => g,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                pc += 1;
            }
            OP_SLOAD => {
                let key = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let warm = state.touch_slot(frame.storage_addr, key);
                charge!(if warm { G_SLOAD_WARM } else { G_SLOAD_COLD });
                let (val, _) = state.sload(&frame.storage_addr, &key);
                if let Err(s) = push1(&mut stack, val) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_SSTORE => {
                if frame.is_static {
                    return fail(ExecStatus::WriteProtection, frame.gas_limit - gas_left, opcodes_executed);
                }
                let key = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let new_val = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let warm = state.touch_slot(frame.storage_addr, key);
                let (cur_val, orig_val) = state.sload(&frame.storage_addr, &key);
                let mut gas_cost = if warm { 0 } else { G_SLOAD_COLD };
                if cur_val == new_val {
                    gas_cost += G_SSTORE_WARM;
                } else if orig_val == cur_val {
                    if orig_val.is_zero() {
                        gas_cost += G_SSTORE_SET;
                    } else {
                        gas_cost += G_SSTORE_RESET;
                        if new_val.is_zero() {
                            state.gas_refund += 4800;
                        }
                    }
                } else {
                    gas_cost += G_SSTORE_WARM;
                }
                charge!(gas_cost);
                state.sstore(frame.storage_addr, key, new_val);
                pc += 1;
            }
            OP_TLOAD => {
                charge!(G_TLOAD);
                let key = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let val = state.tload(&frame.storage_addr, &key);
                if let Err(s) = push1(&mut stack, val) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_TSTORE => {
                if frame.is_static {
                    return fail(ExecStatus::WriteProtection, frame.gas_limit - gas_left, opcodes_executed);
                }
                charge!(G_TSTORE);
                let key = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let val = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                state.tstore(frame.storage_addr, key, val);
                pc += 1;
            }
            OP_JUMP => {
                charge!(G_MID);
                let dest = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                if dest >= jumpdests.len() || !jumpdests[dest] {
                    return fail(ExecStatus::InvalidJump, frame.gas_limit - gas_left, opcodes_executed);
                }
                pc = dest;
            }
            OP_JUMPI => {
                charge!(G_HIGH);
                let dest = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let cond = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                if !cond.is_zero() {
                    if dest >= jumpdests.len() || !jumpdests[dest] {
                        return fail(ExecStatus::InvalidJump, frame.gas_limit - gas_left, opcodes_executed);
                    }
                    pc = dest;
                } else {
                    pc += 1;
                }
            }
            OP_PC => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(pc as u64)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_MSIZE => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(mem.size_bytes() as u64)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_GAS => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::from_u64(gas_left)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_JUMPDEST => {
                charge!(G_JUMPDEST);
                pc += 1;
            }
            OP_PUSH0 => {
                charge!(G_BASE);
                if let Err(s) = push1(&mut stack, U256::ZERO) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_PUSH1..=OP_PUSH32 => {
                charge!(G_VERYLOW);
                let n = (op - OP_PUSH1 + 1) as usize;
                let end = (pc + 1 + n).min(frame.code.len());
                let slice = &frame.code[pc + 1..end];
                let mut val = if slice.len() < n {
                    let mut padded = [0u8; 32];
                    padded[..slice.len()].copy_from_slice(slice);
                    U256::from_be_slice(&padded[..n])
                } else {
                    U256::from_be_slice(slice)
                };
                let _ = &mut val;
                if let Err(s) = push1(&mut stack, val) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1 + n;
            }
            OP_DUP1..=OP_DUP16 => {
                charge!(G_VERYLOW);
                let depth = (op - OP_DUP1 + 1) as usize;
                if stack.len() < depth {
                    return fail(ExecStatus::StackUnderflow, frame.gas_limit - gas_left, opcodes_executed);
                }
                let v = stack[stack.len() - depth];
                if let Err(s) = push1(&mut stack, v) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                pc += 1;
            }
            OP_SWAP1..=OP_SWAP16 => {
                charge!(G_VERYLOW);
                let depth = (op - OP_SWAP1 + 1) as usize;
                if stack.len() <= depth {
                    return fail(ExecStatus::StackUnderflow, frame.gas_limit - gas_left, opcodes_executed);
                }
                let top = stack.len() - 1;
                stack.swap(top, top - depth);
                pc += 1;
            }
            OP_LOG0..=OP_LOG4 => {
                if frame.is_static {
                    return fail(ExecStatus::WriteProtection, frame.gas_limit - gas_left, opcodes_executed);
                }
                let ntopics = (op - OP_LOG0) as usize;
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let mut topics = Vec::with_capacity(ntopics);
                for _ in 0..ntopics {
                    topics.push(match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) });
                }
                charge!(G_LOG + G_LOG_TOPIC * (ntopics as u64) + G_LOG_DATA * (size as u64));
                let (data_slice, mgas) = match mem.read_slice(off, size) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                state.logs.push(LogEntry {
                    addr: frame.storage_addr,
                    topics,
                    data: data_slice.to_vec(),
                });
                pc += 1;
            }
            OP_CREATE2 => {
                if frame.is_static {
                    return fail(ExecStatus::WriteProtection, frame.gas_limit - gas_left, opcodes_executed);
                }
                let endowment = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let salt = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };

                charge!(G_CREATE2 + (G_INITCODE_WORD + G_KECCAK256_WORD) * word_count(size));
                let (init_slice, mgas) = match mem.read_slice(off, size) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                let init_code = init_slice.to_vec();
                let new_addr = derive_create2_address(&frame.storage_addr, &salt, &init_code);
                state.touch_addr(new_addr);

                if frame.depth >= MAX_DEPTH {
                    if let Err(s) = push1(&mut stack, U256::ZERO) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                    pc += 1;
                    continue;
                }

                // EIP-150: forward at most 63/64 of remaining gas
                let child_gas = gas_left - gas_left / 64;
                gas_left -= child_gas;

                let child_res = execute_frame(
                    state,
                    &CallFrame {
                        caller: frame.storage_addr,
                        code_addr: new_addr,
                        storage_addr: new_addr,
                        value: endowment,
                        calldata: &[],
                        code: &init_code,
                        gas_limit: child_gas,
                        is_static: false,
                        depth: frame.depth + 1,
                    },
                );
                opcodes_executed += child_res.opcodes_executed;
                gas_left += child_gas - child_res.gas_used;

                if child_res.status == ExecStatus::Success {
                    let deposit_gas = 200u64 * (child_res.return_data.len() as u64);
                    if gas_left >= deposit_gas {
                        gas_left -= deposit_gas;
                        state.set_account(new_addr, endowment, child_res.return_data);
                        if let Err(s) = push1(&mut stack, addr_to_u256(&new_addr)) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                    } else {
                        if let Err(s) = push1(&mut stack, U256::ZERO) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                    }
                } else {
                    ret_data = child_res.return_data;
                    if let Err(s) = push1(&mut stack, U256::ZERO) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                }
                pc += 1;
            }
            OP_CALL | OP_DELEGATECALL | OP_STATICCALL => {
                let req_gas = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let to_u = match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let val = if op == OP_CALL {
                    match pop1(&mut stack) { Ok(v) => v, Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) }
                } else {
                    U256::ZERO
                };
                let args_off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let args_len = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let ret_off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let ret_len = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };

                if op == OP_CALL && frame.is_static && !val.is_zero() {
                    return fail(ExecStatus::WriteProtection, frame.gas_limit - gas_left, opcodes_executed);
                }

                let target = u256_to_addr(&to_u);
                let warm = state.touch_addr(target);
                charge!(if warm { G_CALL_WARM } else { G_CALL_COLD });

                let (args_slice, mg1) = match mem.read_slice(args_off, args_len) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                let args_vec = args_slice.to_vec();
                charge!(mg1);
                let mg2 = match mem.ensure_range(ret_off, ret_len) {
                    Ok(g) => g,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mg2);

                if frame.depth >= MAX_DEPTH {
                    if let Err(s) = push1(&mut stack, U256::ZERO) { return fail(s, frame.gas_limit - gas_left, opcodes_executed); }
                    pc += 1;
                    continue;
                }

                let max_fwd = gas_left - gas_left / 64;
                let fwd_gas = req_gas.0[0].min(max_fwd);
                gas_left -= fwd_gas;

                let child_code = state.get_code(&target).to_vec();
                let snapshot_storage = state.storage.clone();
                let snapshot_transient = state.transient.clone();

                let child_res = execute_frame(
                    state,
                    &CallFrame {
                        caller: if op == OP_DELEGATECALL { frame.caller } else { frame.storage_addr },
                        code_addr: target,
                        storage_addr: if op == OP_DELEGATECALL { frame.storage_addr } else { target },
                        value: if op == OP_DELEGATECALL { frame.value } else { val },
                        calldata: &args_vec,
                        code: &child_code,
                        gas_limit: fwd_gas,
                        is_static: frame.is_static || op == OP_STATICCALL,
                        depth: frame.depth + 1,
                    },
                );
                opcodes_executed += child_res.opcodes_executed;
                gas_left += fwd_gas - child_res.gas_used;

                let ok = child_res.status == ExecStatus::Success;
                if !ok {
                    state.storage = snapshot_storage;
                    state.transient = snapshot_transient;
                }
                ret_data = child_res.return_data;
                let copy_len = ret_len.min(ret_data.len());
                if copy_len > 0 {
                    let _ = mem.write_slice(ret_off, &ret_data[..copy_len]);
                }
                if let Err(s) = push1(&mut stack, U256::from_u64(if ok { 1 } else { 0 })) {
                    return fail(s, frame.gas_limit - gas_left, opcodes_executed);
                }
                pc += 1;
            }
            OP_RETURN | OP_REVERT => {
                let off = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let size = match pop1(&mut stack) { Ok(v) => v.as_usize_sat(), Err(s) => return fail(s, frame.gas_limit - gas_left, opcodes_executed) };
                let (slice, mgas) = match mem.read_slice(off, size) {
                    Ok(v) => v,
                    Err(()) => return fail(ExecStatus::MemoryLimit, frame.gas_limit - gas_left, opcodes_executed),
                };
                charge!(mgas);
                return ExecResult {
                    status: if op == OP_RETURN { ExecStatus::Success } else { ExecStatus::Reverted },
                    gas_used: frame.gas_limit - gas_left,
                    return_data: slice.to_vec(),
                    opcodes_executed,
                };
            }
            _ => {
                return fail(ExecStatus::InvalidOpcode, frame.gas_limit - gas_left, opcodes_executed);
            }
        }
    }

    ExecResult {
        status: ExecStatus::Success,
        gas_used: frame.gas_limit - gas_left,
        return_data: Vec::new(),
        opcodes_executed,
    }
}

fn fail(status: ExecStatus, gas_used: u64, opcodes_executed: u64) -> ExecResult {
    ExecResult {
        status,
        gas_used,
        return_data: Vec::new(),
        opcodes_executed,
    }
}
