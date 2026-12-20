use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct CharClass {
    pub bits: [u64; 4],
}

impl CharClass {
    pub fn empty() -> Self {
        Self { bits: [0; 4] }
    }

    #[inline]
    pub fn insert(&mut self, b: u8) {
        self.bits[(b >> 6) as usize] |= 1u64 << (b & 63);
    }

    pub fn insert_range(&mut self, lo: u8, hi: u8) {
        let mut c = lo;
        loop {
            self.insert(c);
            if c == hi {
                break;
            }
            c += 1;
        }
    }

    pub fn negate(&mut self) {
        for w in &mut self.bits {
            *w = !*w;
        }
    }

    #[inline]
    pub fn contains(&self, b: u8) -> bool {
        (self.bits[(b >> 6) as usize] >> (b & 63)) & 1 != 0
    }

    pub fn union_with(&mut self, other: &CharClass) {
        for i in 0..4 {
            self.bits[i] |= other.bits[i];
        }
    }

    pub fn digits() -> Self {
        let mut c = Self::empty();
        c.insert_range(b'0', b'9');
        c
    }

    pub fn word() -> Self {
        let mut c = Self::empty();
        c.insert_range(b'0', b'9');
        c.insert_range(b'A', b'Z');
        c.insert_range(b'a', b'z');
        c.insert(b'_');
        c
    }

    pub fn space() -> Self {
        let mut c = Self::empty();
        for &b in b" \t\n\r\x0c" {
            c.insert(b);
        }
        c
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PostOp {
    Byte(u8),
    Any,
    Class(u16),
    AnchorStart,
    AnchorEnd,
    Concat,
    Alt,
    Star,
    Plus,
    Quest,
}

pub struct PostfixProgram {
    pub ops: Vec<PostOp>,
    pub classes: Vec<CharClass>,
}

#[derive(Clone, Copy)]
struct Frame {
    n_alt: u32,
    n_atom: u32,
    atom_start: usize,
}

fn parse_escape_byte(pat: &[u8], idx: &mut usize) -> Option<Result<u8, CharClass>> {
    if *idx >= pat.len() {
        return None;
    }
    let c = pat[*idx];
    *idx += 1;
    match c {
        b'n' => Some(Ok(b'\n')),
        b'r' => Some(Ok(b'\r')),
        b't' => Some(Ok(b'\t')),
        b'd' => Some(Err(CharClass::digits())),
        b'D' => {
            let mut cls = CharClass::digits();
            cls.negate();
            Some(Err(cls))
        }
        b'w' => Some(Err(CharClass::word())),
        b'W' => {
            let mut cls = CharClass::word();
            cls.negate();
            Some(Err(cls))
        }
        b's' => Some(Err(CharClass::space())),
        b'S' => {
            let mut cls = CharClass::space();
            cls.negate();
            Some(Err(cls))
        }
        other => Some(Ok(other)),
    }
}

fn parse_char_class(pat: &[u8], idx: &mut usize) -> Option<CharClass> {
    let mut cls = CharClass::empty();
    let mut negated = false;
    if *idx < pat.len() && pat[*idx] == b'^' {
        negated = true;
        *idx += 1;
    }
    let mut first = true;
    let mut prev_single: Option<u8> = None;
    while *idx < pat.len() {
        let c = pat[*idx];
        if c == b']' && !first {
            *idx += 1;
            if negated {
                cls.negate();
            }
            return Some(cls);
        }
        first = false;
        if c == b'-' && prev_single.is_some() && *idx + 1 < pat.len() && pat[*idx + 1] != b']' {
            *idx += 1;
            let lo = prev_single.take().unwrap();
            let hi = if pat[*idx] == b'\\' {
                *idx += 1;
                match parse_escape_byte(pat, idx)? {
                    Ok(b) => b,
                    Err(_) => return None,
                }
            } else {
                let b = pat[*idx];
                *idx += 1;
                b
            };
            if lo > hi {
                return None;
            }
            cls.insert_range(lo, hi);
            continue;
        }
        if c == b'\\' {
            *idx += 1;
            match parse_escape_byte(pat, idx)? {
                Ok(b) => {
                    cls.insert(b);
                    prev_single = Some(b);
                }
                Err(sub) => {
                    cls.union_with(&sub);
                    prev_single = None;
                }
            }
        } else {
            *idx += 1;
            cls.insert(c);
            prev_single = Some(c);
        }
    }
    None
}

fn parse_repeat(pat: &[u8], idx: &mut usize) -> Option<(usize, Option<usize>)> {
    let mut pos = *idx;
    if pos >= pat.len() || !pat[pos].is_ascii_digit() {
        return None;
    }
    let mut min_v: usize = 0;
    while pos < pat.len() && pat[pos].is_ascii_digit() {
        min_v = min_v.checked_mul(10)?.checked_add((pat[pos] - b'0') as usize)?;
        pos += 1;
    }
    if min_v > 64 {
        return None;
    }
    if pos < pat.len() && pat[pos] == b'}' {
        *idx = pos + 1;
        return Some((min_v, Some(min_v)));
    }
    if pos >= pat.len() || pat[pos] != b',' {
        return None;
    }
    pos += 1;
    if pos < pat.len() && pat[pos] == b'}' {
        *idx = pos + 1;
        return Some((min_v, None));
    }
    if pos >= pat.len() || !pat[pos].is_ascii_digit() {
        return None;
    }
    let mut max_v: usize = 0;
    while pos < pat.len() && pat[pos].is_ascii_digit() {
        max_v = max_v.checked_mul(10)?.checked_add((pat[pos] - b'0') as usize)?;
        pos += 1;
    }
    if max_v > 64 || max_v < min_v || pos >= pat.len() || pat[pos] != b'}' {
        return None;
    }
    *idx = pos + 1;
    Some((min_v, Some(max_v)))
}

fn flush_atoms(ops: &mut Vec<PostOp>, n_atom: &mut u32) {
    if *n_atom > 1 {
        *n_atom -= 1;
        ops.push(PostOp::Concat);
    }
}

pub fn compile_to_postfix(pattern: &[u8]) -> Option<PostfixProgram> {
    let mut ops: Vec<PostOp> = Vec::with_capacity(pattern.len() * 2 + 8);
    let mut classes: Vec<CharClass> = Vec::new();
    let mut stack: SmallVec<[Frame; 16]> = SmallVec::new();

    let mut n_alt: u32 = 0;
    let mut n_atom: u32 = 0;
    let mut last_atom_start: usize = 0;

    let mut i = 0;
    while i < pattern.len() {
        let c = pattern[i];
        match c {
            b'(' => {
                flush_atoms(&mut ops, &mut n_atom);
                stack.push(Frame {
                    n_alt,
                    n_atom,
                    atom_start: ops.len(),
                });
                n_alt = 0;
                n_atom = 0;
                i += 1;
                if i + 1 < pattern.len() && pattern[i] == b'?' && pattern[i + 1] == b':' {
                    i += 2;
                }
            }
            b'|' => {
                if n_atom == 0 {
                    return None;
                }
                while n_atom > 1 {
                    n_atom -= 1;
                    ops.push(PostOp::Concat);
                }
                n_atom = 0;
                n_alt += 1;
                i += 1;
            }
            b')' => {
                let frame = stack.pop()?;
                if n_atom == 0 {
                    return None;
                }
                while n_atom > 1 {
                    n_atom -= 1;
                    ops.push(PostOp::Concat);
                }
                for _ in 0..n_alt {
                    ops.push(PostOp::Alt);
                }
                n_alt = frame.n_alt;
                n_atom = frame.n_atom + 1;
                last_atom_start = frame.atom_start;
                i += 1;
            }
            b'*' | b'+' | b'?' => {
                if n_atom == 0 {
                    return None;
                }
                let op = match c {
                    b'*' => PostOp::Star,
                    b'+' => PostOp::Plus,
                    _ => PostOp::Quest,
                };
                ops.push(op);
                i += 1;
            }
            b'{' => {
                if n_atom == 0 {
                    return None;
                }
                let mut next_i = i + 1;
                let (min_r, max_r) = parse_repeat(pattern, &mut next_i)?;
                i = next_i;
                let atom_slice: SmallVec<[PostOp; 32]> = ops[last_atom_start..].iter().copied().collect();
                if atom_slice.is_empty() {
                    return None;
                }
                ops.truncate(last_atom_start);
                if min_r == 0 && max_r == Some(0) {
                    // Replace with empty? Not needed for standard regexes; emit Quest-like or disallow
                    return None;
                }
                let mut emitted = 0usize;
                for _ in 0..min_r {
                    ops.extend_from_slice(&atom_slice);
                    if emitted > 0 {
                        ops.push(PostOp::Concat);
                    }
                    emitted += 1;
                }
                match max_r {
                    None => {
                        ops.extend_from_slice(&atom_slice);
                        ops.push(PostOp::Star);
                        if emitted > 0 {
                            ops.push(PostOp::Concat);
                        }
                    }
                    Some(mx) => {
                        for _ in min_r..mx {
                            ops.extend_from_slice(&atom_slice);
                            ops.push(PostOp::Quest);
                            if emitted > 0 {
                                ops.push(PostOp::Concat);
                            }
                            emitted += 1;
                        }
                    }
                }
            }
            b'[' => {
                flush_atoms(&mut ops, &mut n_atom);
                i += 1;
                let cls = parse_char_class(pattern, &mut i)?;
                let cid = classes.len() as u16;
                classes.push(cls);
                last_atom_start = ops.len();
                ops.push(PostOp::Class(cid));
                n_atom += 1;
            }
            b'.' => {
                flush_atoms(&mut ops, &mut n_atom);
                last_atom_start = ops.len();
                ops.push(PostOp::Any);
                n_atom += 1;
                i += 1;
            }
            b'^' => {
                flush_atoms(&mut ops, &mut n_atom);
                last_atom_start = ops.len();
                ops.push(PostOp::AnchorStart);
                n_atom += 1;
                i += 1;
            }
            b'$' => {
                flush_atoms(&mut ops, &mut n_atom);
                last_atom_start = ops.len();
                ops.push(PostOp::AnchorEnd);
                n_atom += 1;
                i += 1;
            }
            b'\\' => {
                flush_atoms(&mut ops, &mut n_atom);
                i += 1;
                last_atom_start = ops.len();
                match parse_escape_byte(pattern, &mut i)? {
                    Ok(b) => ops.push(PostOp::Byte(b)),
                    Err(cls) => {
                        let cid = classes.len() as u16;
                        classes.push(cls);
                        ops.push(PostOp::Class(cid));
                    }
                }
                n_atom += 1;
            }
            other => {
                flush_atoms(&mut ops, &mut n_atom);
                last_atom_start = ops.len();
                ops.push(PostOp::Byte(other));
                n_atom += 1;
                i += 1;
            }
        }
    }

    if !stack.is_empty() || n_atom == 0 {
        return None;
    }
    while n_atom > 1 {
        n_atom -= 1;
        ops.push(PostOp::Concat);
    }
    for _ in 0..n_alt {
        ops.push(PostOp::Alt);
    }

    Some(PostfixProgram { ops, classes })
}
