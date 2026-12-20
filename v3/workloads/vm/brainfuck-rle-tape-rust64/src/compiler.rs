use alloc::vec::Vec;

#[derive(Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Op {
    Add,      // cell[ptr] = cell[ptr].wrapping_add(arg as u8)
    Move,     // ptr = wrap(ptr + arg)
    Clear,    // cell[ptr] = 0
    Scan,     // while cell[ptr] != 0 { ptr = wrap(ptr + arg) }
    MulAdd,   // if cell[ptr] != 0 { cell[ptr + arg] += cell[ptr] * mul; cell[ptr] = 0 } (single-target copy-mul)
    Out,      // emit cell[ptr]
    In,       // read byte into cell[ptr] (0 on EOF)
    Jz,       // if cell[ptr] == 0 { pc = arg as usize }
    Jnz,      // if cell[ptr] != 0 { pc = arg as usize }
}

#[derive(Clone, Copy)]
pub struct Instr {
    pub op: Op,
    pub arg: i32,
}

impl Instr {
    pub fn tag_byte(self) -> u8 {
        self.op as u8
    }
}

pub fn compile_rle(src: &[u8]) -> Result<Vec<Instr>, ()> {
    // Strip non-BF characters first so idiom detection works across whitespace/comments.
    let mut clean: Vec<u8> = Vec::with_capacity(src.len());
    for &b in src {
        match b {
            b'+' | b'-' | b'>' | b'<' | b'.' | b',' | b'[' | b']' => clean.push(b),
            _ => {}
        }
    }

    let mut code: Vec<Instr> = Vec::new();
    let mut stack: Vec<usize> = Vec::new();
    let n = clean.len();
    let mut i = 0usize;

    while i < n {
        match clean[i] {
            b'+' | b'-' => {
                let mut delta: i32 = 0;
                while i < n && (clean[i] == b'+' || clean[i] == b'-') {
                    delta += if clean[i] == b'+' { 1 } else { -1 };
                    i += 1;
                }
                let byte_delta = ((delta % 256) + 256) % 256;
                if byte_delta != 0 {
                    code.push(Instr {
                        op: Op::Add,
                        arg: byte_delta,
                    });
                }
            }
            b'>' | b'<' => {
                let mut shift: i32 = 0;
                while i < n && (clean[i] == b'>' || clean[i] == b'<') {
                    shift += if clean[i] == b'>' { 1 } else { -1 };
                    i += 1;
                }
                if shift != 0 {
                    code.push(Instr {
                        op: Op::Move,
                        arg: shift,
                    });
                }
            }
            b'.' => {
                code.push(Instr { op: Op::Out, arg: 0 });
                i += 1;
            }
            b',' => {
                code.push(Instr { op: Op::In, arg: 0 });
                i += 1;
            }
            b'[' => {
                // Idiom 1: [-] or [+]
                if i + 2 < n && (clean[i + 1] == b'-' || clean[i + 1] == b'+') && clean[i + 2] == b']'
                {
                    code.push(Instr {
                        op: Op::Clear,
                        arg: 0,
                    });
                    i += 3;
                    continue;
                }
                // Idiom 2: [>] or [<] scan loop
                if i + 2 < n && (clean[i + 1] == b'>' || clean[i + 1] == b'<') && clean[i + 2] == b']'
                {
                    let step = if clean[i + 1] == b'>' { 1 } else { -1 };
                    code.push(Instr {
                        op: Op::Scan,
                        arg: step,
                    });
                    i += 3;
                    continue;
                }
                // Idiom 3: [->+<] / [-<+>] single-offset transfer loop
                if i + 5 < n
                    && clean[i + 1] == b'-'
                    && (clean[i + 2] == b'>' || clean[i + 2] == b'<')
                    && clean[i + 3] == b'+'
                    && clean[i + 4]
                        == (if clean[i + 2] == b'>' {
                            b'<'
                        } else {
                            b'>'
                        })
                    && clean[i + 5] == b']'
                {
                    let off = if clean[i + 2] == b'>' { 1 } else { -1 };
                    code.push(Instr {
                        op: Op::MulAdd,
                        arg: off,
                    });
                    i += 6;
                    continue;
                }

                let pos = code.len();
                stack.push(pos);
                code.push(Instr { op: Op::Jz, arg: 0 });
                i += 1;
            }
            b']' => {
                let open_pos = stack.pop().ok_or(())?;
                let close_pos = code.len();
                code[open_pos].arg = close_pos as i32;
                code.push(Instr {
                    op: Op::Jnz,
                    arg: open_pos as i32,
                });
                i += 1;
            }
            _ => {
                i += 1;
            }
        }
    }

    if !stack.is_empty() {
        return Err(());
    }
    Ok(code)
}
