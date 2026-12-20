use alloc::vec;
use alloc::vec::Vec;
use crate::compiler::{Instr, Op};

pub const TAPE_LEN: usize = 30_000;

pub struct BfExecResult {
    pub output: Vec<u8>,
    pub instructions_executed: u64,
    pub final_ptr: usize,
    pub tape_nonzero: usize,
}

pub struct BfVm {
    tape: Vec<u8>,
}

impl BfVm {
    pub fn new() -> Self {
        Self {
            tape: vec![0u8; TAPE_LEN],
        }
    }

    pub fn run_compiled(
        &mut self,
        code: &[Instr],
        input: &[u8],
        max_steps: u64,
    ) -> Result<BfExecResult, ()> {
        self.tape.fill(0);
        let tape = self.tape.as_mut_slice();
        let mut output: Vec<u8> = Vec::new();
        let mut ptr: usize = 0;
        let mut pc: usize = 0;
        let mut in_pos: usize = 0;
        let mut steps: u64 = 0;
        let len = code.len();

        while pc < len {
            if steps >= max_steps {
                return Err(());
            }
            steps += 1;
            let ins = code[pc];
            match ins.op {
                Op::Add => {
                    tape[ptr] = tape[ptr].wrapping_add(ins.arg as u8);
                }
                Op::Move => {
                    ptr = wrap_ptr(ptr, ins.arg);
                }
                Op::Clear => {
                    tape[ptr] = 0;
                }
                Op::Scan => {
                    while tape[ptr] != 0 {
                        ptr = wrap_ptr(ptr, ins.arg);
                    }
                }
                Op::MulAdd => {
                    let v = tape[ptr];
                    if v != 0 {
                        let dst = wrap_ptr(ptr, ins.arg);
                        tape[dst] = tape[dst].wrapping_add(v);
                        tape[ptr] = 0;
                    }
                }
                Op::Out => {
                    output.push(tape[ptr]);
                }
                Op::In => {
                    let b = if in_pos < input.len() {
                        let ch = input[in_pos];
                        in_pos += 1;
                        ch
                    } else {
                        0
                    };
                    tape[ptr] = b;
                }
                Op::Jz => {
                    if tape[ptr] == 0 {
                        pc = ins.arg as usize;
                    }
                }
                Op::Jnz => {
                    if tape[ptr] != 0 {
                        pc = ins.arg as usize;
                    }
                }
            }
            pc += 1;
        }

        let mut nonzero = 0usize;
        for &b in tape.iter() {
            if b != 0 {
                nonzero += 1;
            }
        }

        Ok(BfExecResult {
            output,
            instructions_executed: steps,
            final_ptr: ptr,
            tape_nonzero: nonzero,
        })
    }
}

#[inline(always)]
fn wrap_ptr(ptr: usize, delta: i32) -> usize {
    let p = (ptr as i32) + delta;
    p.rem_euclid(TAPE_LEN as i32) as usize
}

/// Unoptimized naive reference interpreter (for differential verification on smaller inputs).
pub fn run_naive(src: &[u8], input: &[u8], max_steps: u64) -> Result<Vec<u8>, ()> {
    let mut clean: Vec<u8> = Vec::new();
    for &b in src {
        match b {
            b'+' | b'-' | b'>' | b'<' | b'.' | b',' | b'[' | b']' => clean.push(b),
            _ => {}
        }
    }
    let mut jump = vec![0usize; clean.len()];
    let mut stack: Vec<usize> = Vec::new();
    for (i, &b) in clean.iter().enumerate() {
        if b == b'[' {
            stack.push(i);
        } else if b == b']' {
            let j = stack.pop().ok_or(())?;
            jump[j] = i;
            jump[i] = j;
        }
    }
    if !stack.is_empty() {
        return Err(());
    }

    let mut tape = vec![0u8; TAPE_LEN];
    let mut out = Vec::new();
    let mut ptr = 0usize;
    let mut pc = 0usize;
    let mut in_pos = 0usize;
    let mut steps = 0u64;

    while pc < clean.len() {
        if steps >= max_steps {
            return Err(());
        }
        steps += 1;
        match clean[pc] {
            b'+' => tape[ptr] = tape[ptr].wrapping_add(1),
            b'-' => tape[ptr] = tape[ptr].wrapping_sub(1),
            b'>' => ptr = if ptr + 1 == TAPE_LEN { 0 } else { ptr + 1 },
            b'<' => ptr = if ptr == 0 { TAPE_LEN - 1 } else { ptr - 1 },
            b'.' => out.push(tape[ptr]),
            b',' => {
                tape[ptr] = if in_pos < input.len() {
                    let ch = input[in_pos];
                    in_pos += 1;
                    ch
                } else {
                    0
                };
            }
            b'[' => {
                if tape[ptr] == 0 {
                    pc = jump[pc];
                }
            }
            b']' => {
                if tape[ptr] != 0 {
                    pc = jump[pc];
                }
            }
            _ => {}
        }
        pc += 1;
    }
    Ok(out)
}
