//! Bitvector/algebraic expression language, S-expression parser, and concrete evaluator.

use crate::union_find::Id;
use smallvec::SmallVec;

pub type Children = SmallVec<[Id; 3]>;

#[derive(Debug, Copy, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
#[repr(u8)]
pub enum Op {
    // Leaves
    Const = 0,
    Var = 1,
    // Unary
    Neg = 2,
    Not = 3,
    Abs = 4,
    // Binary arithmetic
    Add = 5,
    Sub = 6,
    Mul = 7,
    DivU = 8,
    RemU = 9,
    // Bitwise & shift
    And = 10,
    Or = 11,
    Xor = 12,
    Shl = 13,
    ShrU = 14,
    Rotl = 15,
    // Comparison / min-max / ternary
    MinU = 16,
    MaxU = 17,
    Eq = 18,
    Select = 19,
}

impl Op {
    pub fn arity(self) -> usize {
        match self {
            Op::Const | Op::Var => 0,
            Op::Neg | Op::Not | Op::Abs => 1,
            Op::Add
            | Op::Sub
            | Op::Mul
            | Op::DivU
            | Op::RemU
            | Op::And
            | Op::Or
            | Op::Xor
            | Op::Shl
            | Op::ShrU
            | Op::Rotl
            | Op::MinU
            | Op::MaxU
            | Op::Eq => 2,
            Op::Select => 3,
        }
    }

    pub fn is_commutative(self) -> bool {
        matches!(
            self,
            Op::Add | Op::Mul | Op::And | Op::Or | Op::Xor | Op::MinU | Op::MaxU | Op::Eq
        )
    }

    pub fn from_str(s: &str) -> Option<Self> {
        Some(match s {
            "neg" => Op::Neg,
            "not" | "~" => Op::Not,
            "abs" => Op::Abs,
            "+" | "add" => Op::Add,
            "-" | "sub" => Op::Sub,
            "*" | "mul" => Op::Mul,
            "/" | "divu" => Op::DivU,
            "%" | "remu" => Op::RemU,
            "&" | "and" => Op::And,
            "|" | "or" => Op::Or,
            "^" | "xor" => Op::Xor,
            "<<" | "shl" => Op::Shl,
            ">>" | "shru" => Op::ShrU,
            "rotl" => Op::Rotl,
            "minu" => Op::MinU,
            "maxu" => Op::MaxU,
            "==" | "eq" => Op::Eq,
            "select" => Op::Select,
            _ => return None,
        })
    }

    pub fn name(self) -> &'static str {
        match self {
            Op::Const => "const",
            Op::Var => "var",
            Op::Neg => "neg",
            Op::Not => "~",
            Op::Abs => "abs",
            Op::Add => "+",
            Op::Sub => "-",
            Op::Mul => "*",
            Op::DivU => "/",
            Op::RemU => "%",
            Op::And => "&",
            Op::Or => "|",
            Op::Xor => "^",
            Op::Shl => "<<",
            Op::ShrU => ">>",
            Op::Rotl => "rotl",
            Op::MinU => "minu",
            Op::MaxU => "maxu",
            Op::Eq => "==",
            Op::Select => "select",
        }
    }
}

/// Compact hashconsed E-Node storing operator tag, optional payload (const or var id),
/// and up to 3 inline e-class children.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ENode {
    pub op: Op,
    pub payload: u32,
    pub children: Children,
}

impl ENode {
    #[inline]
    pub fn constant(v: u32) -> Self {
        Self {
            op: Op::Const,
            payload: v,
            children: Children::new(),
        }
    }

    #[inline]
    pub fn var(v: u32) -> Self {
        Self {
            op: Op::Var,
            payload: v,
            children: Children::new(),
        }
    }

    #[inline]
    pub fn unary(op: Op, a: Id) -> Self {
        let mut children = Children::new();
        children.push(a);
        Self {
            op,
            payload: 0,
            children,
        }
    }

    #[inline]
    pub fn binary(op: Op, a: Id, b: Id) -> Self {
        let mut children = Children::new();
        children.push(a);
        children.push(b);
        Self {
            op,
            payload: 0,
            children,
        }
    }

    #[inline]
    pub fn ternary(op: Op, a: Id, b: Id, c: Id) -> Self {
        let mut children = Children::new();
        children.push(a);
        children.push(b);
        children.push(c);
        Self {
            op,
            payload: 0,
            children,
        }
    }

    #[inline]
    pub fn with_children(op: Op, payload: u32, children: Children) -> Self {
        Self {
            op,
            payload,
            children,
        }
    }

    #[inline]
    pub fn eval_op(&self, args: &[u32]) -> Option<u32> {
        Some(match self.op {
            Op::Const => self.payload,
            Op::Var => return None,
            Op::Neg => 0u32.wrapping_sub(args[0]),
            Op::Not => !args[0],
            Op::Abs => (args[0] as i32).wrapping_abs() as u32,
            Op::Add => args[0].wrapping_add(args[1]),
            Op::Sub => args[0].wrapping_sub(args[1]),
            Op::Mul => args[0].wrapping_mul(args[1]),
            Op::DivU => {
                if args[1] == 0 {
                    return None;
                }
                args[0] / args[1]
            }
            Op::RemU => {
                if args[1] == 0 {
                    return None;
                }
                args[0] % args[1]
            }
            Op::And => args[0] & args[1],
            Op::Or => args[0] | args[1],
            Op::Xor => args[0] ^ args[1],
            Op::Shl => args[0].wrapping_shl(args[1]),
            Op::ShrU => args[0].wrapping_shr(args[1]),
            Op::Rotl => args[0].rotate_left(args[1] & 31),
            Op::MinU => args[0].min(args[1]),
            Op::MaxU => args[0].max(args[1]),
            Op::Eq => u32::from(args[0] == args[1]),
            Op::Select => {
                if args[0] != 0 {
                    args[1]
                } else {
                    args[2]
                }
            }
        })
    }
}

/// Flat post-order recursive expression arena (like `egg::RecExpr`).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct RecExpr {
    pub nodes: Vec<ENode>,
}

impl RecExpr {
    pub fn add(&mut self, node: ENode) -> Id {
        let id = Id(self.nodes.len() as u32);
        self.nodes.push(node);
        id
    }

    pub fn root(&self) -> Id {
        Id((self.nodes.len() - 1) as u32)
    }

    /// Evaluates the expression under a variable environment `env[var_id]`.
    pub fn eval(&self, env: &[u32]) -> Option<u32> {
        let mut vals: Vec<u32> = Vec::with_capacity(self.nodes.len());
        let mut args = [0u32; 3];
        for node in &self.nodes {
            let v = match node.op {
                Op::Const => node.payload,
                Op::Var => env[node.payload as usize % env.len()],
                _ => {
                    for (i, &c) in node.children.iter().enumerate() {
                        args[i] = vals[c.index()];
                    }
                    node.eval_op(&args[..node.children.len()])?
                }
            };
            vals.push(v);
        }
        vals.last().copied()
    }

    /// Serializes canonical prefix fingerprint bytes for hashing.
    pub fn encode_bytes(&self, out: &mut Vec<u8>) {
        out.extend_from_slice(&(self.nodes.len() as u32).to_le_bytes());
        for node in &self.nodes {
            out.push(node.op as u8);
            out.extend_from_slice(&node.payload.to_le_bytes());
            out.push(node.children.len() as u8);
            for &c in &node.children {
                out.extend_from_slice(&c.0.to_le_bytes());
            }
        }
    }
}

/// S-expression parser into `RecExpr`. Variables are mapped deterministically:
/// `x`->0, `y`->1, `z`->2, `w`->3, `a`->4, `b`->5, `c`->6, `d`->7, `k`->8, `m`->9.
pub fn var_name_to_id(name: &str) -> u32 {
    match name {
        "x" => 0,
        "y" => 1,
        "z" => 2,
        "w" => 3,
        "a" => 4,
        "b" => 5,
        "c" => 6,
        "d" => 7,
        "k" => 8,
        "m" => 9,
        _ => {
            let mut h: u32 = 2166136261;
            for b in name.bytes() {
                h ^= b as u32;
                h = h.wrapping_mul(16777619);
            }
            10 + (h % 22)
        }
    }
}

pub fn tokenize(s: &str) -> Vec<&str> {
    let mut tokens = Vec::new();
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        if b.is_ascii_whitespace() {
            i += 1;
        } else if b == b'(' || b == b')' {
            tokens.push(&s[i..i + 1]);
            i += 1;
        } else {
            let start = i;
            while i < bytes.len()
                && !bytes[i].is_ascii_whitespace()
                && bytes[i] != b'('
                && bytes[i] != b')'
            {
                i += 1;
            }
            tokens.push(&s[start..i]);
        }
    }
    tokens
}

pub fn parse_sexpr(s: &str) -> RecExpr {
    let tokens = tokenize(s);
    let mut pos = 0usize;
    let mut expr = RecExpr::default();
    let _ = parse_node(&tokens, &mut pos, &mut expr);
    expr
}

fn parse_u32_lit(tok: &str) -> Option<u32> {
    if let Some(hex) = tok.strip_prefix("0x") {
        u32::from_str_radix(hex, 16).ok()
    } else if let Some(neg) = tok.strip_prefix('-') {
        if neg.is_empty() {
            return None;
        }
        neg.parse::<u32>().ok().map(|v| 0u32.wrapping_sub(v))
    } else {
        tok.parse::<u32>().ok()
    }
}

fn parse_node(tokens: &[&str], pos: &mut usize, expr: &mut RecExpr) -> Id {
    let tok = tokens[*pos];
    *pos += 1;
    if tok == "(" {
        let op_tok = tokens[*pos];
        *pos += 1;
        let op = Op::from_str(op_tok).expect("unknown op in sexpr");
        let mut children = Children::new();
        while *pos < tokens.len() && tokens[*pos] != ")" {
            let c = parse_node(tokens, pos, expr);
            children.push(c);
        }
        if *pos < tokens.len() && tokens[*pos] == ")" {
            *pos += 1;
        }
        debug_assert_eq!(children.len(), op.arity());
        expr.add(ENode::with_children(op, 0, children))
    } else if let Some(val) = parse_u32_lit(tok) {
        expr.add(ENode::constant(val))
    } else {
        expr.add(ENode::var(var_name_to_id(tok)))
    }
}
