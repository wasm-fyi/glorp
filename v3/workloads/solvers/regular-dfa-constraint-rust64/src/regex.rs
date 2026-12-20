use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Clone)]
pub enum AstNode {
    Empty,
    SymbolMask(u16),
    Concat(Vec<AstNode>),
    Alt(Vec<AstNode>),
    Repeat {
        inner: alloc::boxed::Box<AstNode>,
        min: usize,
        max: Option<usize>,
    },
}

pub struct NfaState {
    pub eps: SmallVec<[usize; 4]>,
    pub trans: SmallVec<[(u8, usize); 4]>,
}

pub struct Nfa {
    pub start: usize,
    pub accept: usize,
    pub alphabet_size: usize,
    pub states: Vec<NfaState>,
}

struct Parser<'a> {
    src: &'a [u8],
    pos: usize,
    alphabet: &'a [u8],
}

impl<'a> Parser<'a> {
    fn peek(&self) -> Option<u8> {
        self.src.get(self.pos).copied()
    }

    fn next(&mut self) -> Option<u8> {
        let b = self.peek()?;
        self.pos += 1;
        Some(b)
    }

    fn symbol_idx(&self, ch: u8) -> Option<usize> {
        self.alphabet.iter().position(|&c| c == ch)
    }

    fn parse_alt(&mut self) -> AstNode {
        let mut branches = vec![self.parse_concat()];
        while self.peek() == Some(b'|') {
            self.next();
            branches.push(self.parse_concat());
        }
        if branches.len() == 1 {
            branches.pop().unwrap()
        } else {
            AstNode::Alt(branches)
        }
    }

    fn parse_concat(&mut self) -> AstNode {
        let mut items = Vec::new();
        while let Some(c) = self.peek() {
            if c == b')' || c == b'|' {
                break;
            }
            items.push(self.parse_quantified());
        }
        if items.is_empty() {
            AstNode::Empty
        } else if items.len() == 1 {
            items.pop().unwrap()
        } else {
            AstNode::Concat(items)
        }
    }

    fn parse_quantified(&mut self) -> AstNode {
        let mut node = self.parse_atom();
        loop {
            match self.peek() {
                Some(b'*') => {
                    self.next();
                    node = AstNode::Repeat {
                        inner: alloc::boxed::Box::new(node),
                        min: 0,
                        max: None,
                    };
                }
                Some(b'+') => {
                    self.next();
                    node = AstNode::Repeat {
                        inner: alloc::boxed::Box::new(node),
                        min: 1,
                        max: None,
                    };
                }
                Some(b'?') => {
                    self.next();
                    node = AstNode::Repeat {
                        inner: alloc::boxed::Box::new(node),
                        min: 0,
                        max: Some(1),
                    };
                }
                Some(b'{') => {
                    self.next();
                    let min = self.parse_num();
                    let max = if self.peek() == Some(b',') {
                        self.next();
                        if self.peek() == Some(b'}') {
                            None
                        } else {
                            Some(self.parse_num())
                        }
                    } else {
                        Some(min)
                    };
                    if self.peek() == Some(b'}') {
                        self.next();
                    }
                    node = AstNode::Repeat {
                        inner: alloc::boxed::Box::new(node),
                        min,
                        max,
                    };
                }
                _ => break,
            }
        }
        node
    }

    fn parse_num(&mut self) -> usize {
        let mut v = 0usize;
        while let Some(c) = self.peek() {
            if c.is_ascii_digit() {
                v = v * 10 + (c - b'0') as usize;
                self.next();
            } else {
                break;
            }
        }
        v
    }

    fn parse_atom(&mut self) -> AstNode {
        match self.next() {
            Some(b'(') => {
                let inner = self.parse_alt();
                if self.peek() == Some(b')') {
                    self.next();
                }
                inner
            }
            Some(b'[') => {
                let mut neg = false;
                if self.peek() == Some(b'^') {
                    neg = true;
                    self.next();
                }
                let mut mask: u16 = 0;
                while let Some(c) = self.next() {
                    if c == b']' {
                        break;
                    }
                    if let Some(idx) = self.symbol_idx(c) {
                        mask |= 1u16 << idx;
                    }
                }
                if neg {
                    let all = (1u16 << self.alphabet.len()) - 1;
                    mask = all & !mask;
                }
                AstNode::SymbolMask(mask)
            }
            Some(b'.') => {
                let all = (1u16 << self.alphabet.len()) - 1;
                AstNode::SymbolMask(all)
            }
            Some(ch) => {
                if let Some(idx) = self.symbol_idx(ch) {
                    AstNode::SymbolMask(1u16 << idx)
                } else {
                    AstNode::Empty
                }
            }
            None => AstNode::Empty,
        }
    }
}

impl Nfa {
    fn new_state(&mut self) -> usize {
        let id = self.states.len();
        self.states.push(NfaState {
            eps: SmallVec::new(),
            trans: SmallVec::new(),
        });
        id
    }

    fn compile_node(&mut self, node: &AstNode) -> (usize, usize) {
        match node {
            AstNode::Empty => {
                let s = self.new_state();
                let e = self.new_state();
                self.states[s].eps.push(e);
                (s, e)
            }
            AstNode::SymbolMask(mask) => {
                let s = self.new_state();
                let e = self.new_state();
                for sym in 0..self.alphabet_size {
                    if (mask & (1u16 << sym)) != 0 {
                        self.states[s].trans.push((sym as u8, e));
                    }
                }
                (s, e)
            }
            AstNode::Concat(items) => {
                if items.is_empty() {
                    return self.compile_node(&AstNode::Empty);
                }
                let (first_s, mut cur_e) = self.compile_node(&items[0]);
                for it in &items[1..] {
                    let (ns, ne) = self.compile_node(it);
                    self.states[cur_e].eps.push(ns);
                    cur_e = ne;
                }
                (first_s, cur_e)
            }
            AstNode::Alt(branches) => {
                let s = self.new_state();
                let e = self.new_state();
                for br in branches {
                    let (bs, be) = self.compile_node(br);
                    self.states[s].eps.push(bs);
                    self.states[be].eps.push(e);
                }
                (s, e)
            }
            AstNode::Repeat { inner, min, max } => {
                let s = self.new_state();
                let mut cur = s;
                for _ in 0..*min {
                    let (is, ie) = self.compile_node(inner);
                    self.states[cur].eps.push(is);
                    cur = ie;
                }
                match max {
                    None => {
                        let loop_s = self.new_state();
                        let loop_e = self.new_state();
                        let (is, ie) = self.compile_node(inner);
                        self.states[cur].eps.push(loop_s);
                        self.states[loop_s].eps.push(is);
                        self.states[loop_s].eps.push(loop_e);
                        self.states[ie].eps.push(is);
                        self.states[ie].eps.push(loop_e);
                        (s, loop_e)
                    }
                    Some(mx) => {
                        let end = self.new_state();
                        let opt_count = mx.saturating_sub(*min);
                        for _ in 0..opt_count {
                            let (is, ie) = self.compile_node(inner);
                            self.states[cur].eps.push(is);
                            self.states[cur].eps.push(end);
                            cur = ie;
                        }
                        self.states[cur].eps.push(end);
                        (s, end)
                    }
                }
            }
        }
    }

    pub fn from_regex(pattern: &str, alphabet: &[u8]) -> Self {
        let mut parser = Parser {
            src: pattern.as_bytes(),
            pos: 0,
            alphabet,
        };
        let ast = parser.parse_alt();
        let mut nfa = Nfa {
            start: 0,
            accept: 0,
            alphabet_size: alphabet.len(),
            states: Vec::new(),
        };
        let (s, e) = nfa.compile_node(&ast);
        nfa.start = s;
        nfa.accept = e;
        nfa
    }
}
