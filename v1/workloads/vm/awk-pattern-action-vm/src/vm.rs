use alloc::string::String;
use alloc::vec::Vec;
use core::cmp::Ordering;
use core::hash::{BuildHasherDefault, Hasher};
use hashbrown::HashMap;
use regex_automata::nfa::thompson::pikevm::{Cache, PikeVM};

use crate::value::{make_field_val, AwkVal};

#[derive(Default)]
pub struct FnvHasher(u64);

impl Hasher for FnvHasher {
    fn finish(&self) -> u64 {
        self.0
    }
    fn write(&mut self, bytes: &[u8]) {
        let mut h = if self.0 == 0 { 14695981039346656037 } else { self.0 };
        for &b in bytes {
            h ^= b as u64;
            h = h.wrapping_mul(1099511628211);
        }
        self.0 = h;
    }
}

pub type AwkMap = HashMap<String, AwkVal, BuildHasherDefault<FnvHasher>>;

#[allow(dead_code)]
#[derive(Clone, Debug)]
pub enum Op {
    PushConst(AwkVal),
    LoadVar(u16),
    StoreVar(u16),
    LoadField,
    StoreField,
    ArrGet(u16),
    ArrSet(u16),
    ArrIn(u16),
    ArrAddAssign(u16),
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Concat,
    Neg,
    Not,
    CmpEq,
    CmpNe,
    CmpLt,
    CmpLe,
    CmpGt,
    CmpGe,
    RegexMatch(u16),
    GsubVar(u16),
    SplitField(u16),
    BuiltinLength,
    BuiltinSubstr,
    JoinSubsep(usize),
    Jump(usize),
    JumpIfFalse(usize),
    ForInInit(u16),
    ForInNext(u16, usize),
    EmitTop,
    Pop,
}

#[allow(dead_code)]
#[derive(Clone)]
pub enum Pattern {
    Begin,
    End,
    Always,
    Expr(Vec<Op>),
    Regex(u16),
    Range { start: u16, end: u16 },
}

#[derive(Clone)]
pub struct Rule {
    pub pattern: Pattern,
    pub action: Vec<Op>,
}

pub struct AwkProgram {
    pub regexes: Vec<PikeVM>,
    pub rules: Vec<Rule>,
}

pub struct AwkVm {
    pub vars: Vec<AwkVal>,
    pub arrays: Vec<AwkMap>,
    pub fields: Vec<AwkVal>, // fields[0] == $0, fields[1..=NF] == $1..$NF
    pub fs: String,
    pub ofs: String,
    pub ors: String,
    pub subsep: String,
    pub nr: usize,
    pub fnr: usize,
    pub output: String,
    stack: Vec<AwkVal>,
    for_iters: Vec<Vec<String>>,
    for_pos: Vec<usize>,
    range_active: Vec<bool>,
    re_caches: Vec<Cache>,
}

impl AwkVm {
    pub fn new(num_vars: usize, num_arrays: usize, prog: &AwkProgram) -> Self {
        let mut vars = Vec::with_capacity(num_vars);
        vars.resize(num_vars, AwkVal::Uninit);
        let mut arrays = Vec::with_capacity(num_arrays);
        for _ in 0..num_arrays {
            arrays.push(AwkMap::default());
        }
        let mut re_caches = Vec::with_capacity(prog.regexes.len());
        for re in &prog.regexes {
            re_caches.push(re.create_cache());
        }
        let mut range_active = Vec::with_capacity(prog.rules.len());
        range_active.resize(prog.rules.len(), false);

        Self {
            vars,
            arrays,
            fields: Vec::new(),
            fs: String::from(" "),
            ofs: String::from(" "),
            ors: String::from("\n"),
            subsep: String::from("\x1c"),
            nr: 0,
            fnr: 0,
            output: String::new(),
            stack: Vec::with_capacity(32),
            for_iters: Vec::with_capacity(4),
            for_pos: Vec::with_capacity(4),
            range_active,
            re_caches,
        }
    }

    pub fn split_record(&mut self, line: &str) {
        self.fields.clear();
        self.fields.push(make_field_val(String::from(line)));

        if self.fs == " " {
            let bytes = line.as_bytes();
            let mut i = 0;
            while i < bytes.len() {
                while i < bytes.len() && (bytes[i] == b' ' || bytes[i] == b'\t') {
                    i += 1;
                }
                if i >= bytes.len() {
                    break;
                }
                let start = i;
                while i < bytes.len() && bytes[i] != b' ' && bytes[i] != b'\t' {
                    i += 1;
                }
                self.fields.push(make_field_val(String::from(&line[start..i])));
            }
        } else if !line.is_empty() {
            let sep = self.fs.as_str();
            for part in line.split(sep) {
                self.fields.push(make_field_val(String::from(part)));
            }
        }
    }

    fn rebuild_dollar_zero(&mut self) {
        let mut s = String::new();
        for i in 1..self.fields.len() {
            if i > 1 {
                s.push_str(&self.ofs);
            }
            s.push_str(&self.fields[i].to_str());
        }
        self.fields[0] = make_field_val(s);
    }

    #[inline]
    fn pop(&mut self) -> AwkVal {
        self.stack.pop().unwrap_or(AwkVal::Uninit)
    }

    fn matches_regex(&mut self, prog: &AwkProgram, re_idx: u16, text: &str) -> bool {
        let idx = re_idx as usize;
        prog.regexes[idx].is_match(&mut self.re_caches[idx], text)
    }

    fn exec_ops(&mut self, prog: &AwkProgram, ops: &[Op]) {
        let mut pc = 0usize;
        while pc < ops.len() {
            match &ops[pc] {
                Op::PushConst(v) => self.stack.push(v.clone()),
                Op::LoadVar(id) => {
                    let v = self.vars[*id as usize].clone();
                    self.stack.push(v);
                }
                Op::StoreVar(id) => {
                    let v = self.pop();
                    self.vars[*id as usize] = v;
                }
                Op::LoadField => {
                    let idx_val = self.pop().to_num();
                    let idx = if idx_val < 0.0 { 0 } else { idx_val as usize };
                    let val = if idx < self.fields.len() {
                        self.fields[idx].clone()
                    } else {
                        AwkVal::Str(String::new())
                    };
                    self.stack.push(val);
                }
                Op::StoreField => {
                    let val = self.pop();
                    let idx = self.pop().to_num() as usize;
                    if idx == 0 {
                        let s = val.to_str();
                        self.split_record(&s);
                    } else {
                        while self.fields.len() <= idx {
                            self.fields.push(AwkVal::Str(String::new()));
                        }
                        self.fields[idx] = val;
                        self.rebuild_dollar_zero();
                    }
                }
                Op::ArrGet(aid) => {
                    let k = self.pop().to_str();
                    let v = self.arrays[*aid as usize]
                        .get(&k)
                        .cloned()
                        .unwrap_or(AwkVal::Uninit);
                    self.stack.push(v);
                }
                Op::ArrSet(aid) => {
                    let val = self.pop();
                    let k = self.pop().to_str();
                    self.arrays[*aid as usize].insert(k, val);
                }
                Op::ArrIn(aid) => {
                    let k = self.pop().to_str();
                    let exists = self.arrays[*aid as usize].contains_key(&k);
                    self.stack.push(AwkVal::Num(if exists { 1.0 } else { 0.0 }));
                }
                Op::ArrAddAssign(aid) => {
                    let delta = self.pop().to_num();
                    let k = self.pop().to_str();
                    let entry = self.arrays[*aid as usize]
                        .entry(k)
                        .or_insert(AwkVal::Num(0.0));
                    let cur = entry.to_num();
                    *entry = AwkVal::Num(cur + delta);
                }
                Op::Add => {
                    let b = self.pop().to_num();
                    let a = self.pop().to_num();
                    self.stack.push(AwkVal::Num(a + b));
                }
                Op::Sub => {
                    let b = self.pop().to_num();
                    let a = self.pop().to_num();
                    self.stack.push(AwkVal::Num(a - b));
                }
                Op::Mul => {
                    let b = self.pop().to_num();
                    let a = self.pop().to_num();
                    self.stack.push(AwkVal::Num(a * b));
                }
                Op::Div => {
                    let b = self.pop().to_num();
                    let a = self.pop().to_num();
                    self.stack.push(AwkVal::Num(if b == 0.0 { 0.0 } else { a / b }));
                }
                Op::Mod => {
                    let b = self.pop().to_num() as i64;
                    let a = self.pop().to_num() as i64;
                    self.stack.push(AwkVal::Num(if b == 0 { 0.0 } else { (a % b) as f64 }));
                }
                Op::Concat => {
                    let b = self.pop().to_str();
                    let mut a = self.pop().to_str();
                    a.push_str(&b);
                    self.stack.push(AwkVal::Str(a));
                }
                Op::Neg => {
                    let a = self.pop().to_num();
                    self.stack.push(AwkVal::Num(-a));
                }
                Op::Not => {
                    let b = self.pop().to_bool();
                    self.stack.push(AwkVal::Num(if b { 0.0 } else { 1.0 }));
                }
                Op::CmpEq | Op::CmpNe | Op::CmpLt | Op::CmpLe | Op::CmpGt | Op::CmpGe => {
                    let b = self.pop();
                    let a = self.pop();
                    let ord = a.awk_cmp(&b);
                    let res = match &ops[pc] {
                        Op::CmpEq => ord == Ordering::Equal,
                        Op::CmpNe => ord != Ordering::Equal,
                        Op::CmpLt => ord == Ordering::Less,
                        Op::CmpLe => ord != Ordering::Greater,
                        Op::CmpGt => ord == Ordering::Greater,
                        Op::CmpGe => ord != Ordering::Less,
                        _ => false,
                    };
                    self.stack.push(AwkVal::Num(if res { 1.0 } else { 0.0 }));
                }
                Op::RegexMatch(re_idx) => {
                    let target = self.pop().to_str();
                    let matched = self.matches_regex(prog, *re_idx, &target);
                    self.stack.push(AwkVal::Num(if matched { 1.0 } else { 0.0 }));
                }
                Op::GsubVar(re_idx) => {
                    let repl = self.pop().to_str();
                    let target = self.pop().to_str();
                    let idx = *re_idx as usize;
                    let mut out = String::with_capacity(target.len());
                    let mut last = 0usize;
                    let mut count = 0usize;
                    for m in prog.regexes[idx].find_iter(&mut self.re_caches[idx], &target) {
                        out.push_str(&target[last..m.start()]);
                        out.push_str(&repl);
                        last = m.end();
                        count += 1;
                    }
                    out.push_str(&target[last..]);
                    self.stack.push(AwkVal::Str(out));
                    self.stack.push(AwkVal::Num(count as f64));
                }
                Op::SplitField(aid) => {
                    let sep = self.pop().to_str();
                    let src = self.pop().to_str();
                    let arr = &mut self.arrays[*aid as usize];
                    arr.clear();
                    let mut cnt = 0usize;
                    for part in src.split(sep.as_str()) {
                        cnt += 1;
                        arr.insert(crate::value::format_awk_num(cnt as f64), make_field_val(String::from(part)));
                    }
                    self.stack.push(AwkVal::Num(cnt as f64));
                }
                Op::BuiltinLength => {
                    let s = self.pop().to_str();
                    self.stack.push(AwkVal::Num(s.len() as f64));
                }
                Op::BuiltinSubstr => {
                    let len = self.pop().to_num() as usize;
                    let start1 = self.pop().to_num() as usize;
                    let s = self.pop().to_str();
                    let st = start1.saturating_sub(1).min(s.len());
                    let en = st.saturating_add(len).min(s.len());
                    self.stack.push(AwkVal::Str(String::from(&s[st..en])));
                }
                Op::JoinSubsep(n) => {
                    let count = *n;
                    let mut parts: Vec<String> = Vec::with_capacity(count);
                    for _ in 0..count {
                        parts.push(self.pop().to_str());
                    }
                    parts.reverse();
                    let mut joined = String::new();
                    for (i, p) in parts.iter().enumerate() {
                        if i > 0 {
                            joined.push_str(&self.subsep);
                        }
                        joined.push_str(p);
                    }
                    self.stack.push(AwkVal::Str(joined));
                }
                Op::Jump(target) => {
                    pc = *target;
                    continue;
                }
                Op::JumpIfFalse(target) => {
                    if !self.pop().to_bool() {
                        pc = *target;
                        continue;
                    }
                }
                Op::ForInInit(aid) => {
                    let mut keys: Vec<String> = self.arrays[*aid as usize].keys().cloned().collect();
                    keys.sort();
                    self.for_iters.push(keys);
                    self.for_pos.push(0);
                }
                Op::ForInNext(var_id, end_pc) => {
                    let depth = self.for_iters.len() - 1;
                    let pos = self.for_pos[depth];
                    if pos < self.for_iters[depth].len() {
                        let k = self.for_iters[depth][pos].clone();
                        self.for_pos[depth] = pos + 1;
                        self.vars[*var_id as usize] = AwkVal::Str(k);
                    } else {
                        self.for_iters.pop();
                        self.for_pos.pop();
                        pc = *end_pc;
                        continue;
                    }
                }
                Op::EmitTop => {
                    let line = self.pop().to_str();
                    self.output.push_str(&line);
                    self.output.push_str(&self.ors);
                }
                Op::Pop => {
                    let _ = self.pop();
                }
            }
            pc += 1;
        }
    }

    pub fn run(&mut self, prog: &AwkProgram, input_lines: &[String]) {
        // 1. BEGIN rules
        for rule in &prog.rules {
            if matches!(rule.pattern, Pattern::Begin) {
                self.exec_ops(prog, &rule.action);
            }
        }

        // 2. Per-record pattern-action loop
        for line in input_lines {
            self.nr += 1;
            self.fnr += 1;
            self.split_record(line);

            for (ri, rule) in prog.rules.iter().enumerate() {
                let fire = match &rule.pattern {
                    Pattern::Begin | Pattern::End => false,
                    Pattern::Always => true,
                    Pattern::Regex(re_idx) => {
                        let rec = self.fields[0].to_str();
                        self.matches_regex(prog, *re_idx, &rec)
                    }
                    Pattern::Expr(expr_ops) => {
                        self.exec_ops(prog, expr_ops);
                        self.pop().to_bool()
                    }
                    Pattern::Range { start, end } => {
                        let rec = self.fields[0].to_str();
                        if !self.range_active[ri] {
                            if self.matches_regex(prog, *start, &rec) {
                                self.range_active[ri] = !self.matches_regex(prog, *end, &rec);
                                true
                            } else {
                                false
                            }
                        } else {
                            if self.matches_regex(prog, *end, &rec) {
                                self.range_active[ri] = false;
                            }
                            true
                        }
                    }
                };
                if fire {
                    self.exec_ops(prog, &rule.action);
                }
            }
        }

        // 3. END rules
        for rule in &prog.rules {
            if matches!(rule.pattern, Pattern::End) {
                self.exec_ops(prog, &rule.action);
            }
        }
    }
}
