use arrayvec::ArrayVec;
use crate::intern::{Interner, SymId, SYM_NONE};
use crate::lexer::{classify_keyword, punct_text, Lexer, TokFlags, TokKind, Token};
use crate::macro_ring::{HideSet, MacroDef, MacroTable, RingItem, TokenRing, MAX_MACRO_PARAMS};

pub const OUT_TOKEN_CAP: usize = 8192;

#[derive(Clone, Copy)]
struct CondFrame {
    parent_active: bool,
    this_active: bool,
    any_taken: bool,
}

pub struct PreprocStats {
    pub expansions: u32,
    pub pastes: u32,
    pub stringifies: u32,
    pub if_evals: u32,
    pub includes: u32,
    pub errors: u32,
}

impl PreprocStats {
    pub const ZERO: PreprocStats = PreprocStats {
        expansions: 0,
        pastes: 0,
        stringifies: 0,
        if_evals: 0,
        includes: 0,
        errors: 0,
    };
}

pub struct Preprocessor {
    pub ring: TokenRing,
    pub macros: MacroTable,
    pub out: [Token; OUT_TOKEN_CAP],
    pub out_len: usize,
    pub stats: PreprocStats,
    counter_val: i64,
}

impl Preprocessor {
    pub const fn new_uninit() -> Self {
        Self {
            ring: TokenRing::new_uninit(),
            macros: MacroTable::new_uninit(),
            out: [Token::EOF; OUT_TOKEN_CAP],
            out_len: 0,
            stats: PreprocStats::ZERO,
            counter_val: 0,
        }
    }

    pub fn reset(&mut self) {
        self.ring.clear();
        self.macros.reset();
        self.out_len = 0;
        self.stats = PreprocStats::ZERO;
        self.counter_val = 0;
    }

    /// Preprocess a C99 translation unit with a virtual header lookup table
    pub fn process(
        &mut self,
        src: &[u8],
        headers: &[(&[u8], &[u8])],
        interner: &mut Interner,
    ) {
        self.ring.clear();
        self.out_len = 0;

        // Lex top-level source into the token ring
        let mut lex = Lexer::new(src);
        loop {
            let tok = lex.next_token(interner);
            if tok.kind == TokKind::Eof {
                break;
            }
            self.ring.push_back(RingItem {
                tok,
                hide: HideSet::EMPTY,
            });
        }

        let mut cond_stack: ArrayVec<CondFrame, 32> = ArrayVec::new();

        while let Some(item) = self.ring.pop_front() {
            let active = cond_stack.last().map_or(true, |f| f.this_active);

            // Check for preprocessor directive (# at BOL)
            if item.tok.kind == TokKind::Hash && item.tok.is_bol() {
                self.handle_directive(&mut cond_stack, active, headers, interner);
                continue;
            }

            if !active {
                continue;
            }

            // Try macro expansion on identifiers
            if item.tok.kind == TokKind::Ident && !item.tok.flags.contains(TokFlags::NO_EXPAND) {
                if self.try_expand(item, interner) {
                    continue;
                }
            }

            // Emit final C token (classify C99 keywords and merge adjacent string literals)
            self.emit_final_token(item.tok, interner);
        }

        // Append sentinel EOF token
        if self.out_len < OUT_TOKEN_CAP {
            self.out[self.out_len] = Token::EOF;
        }
    }

    fn emit_final_token(&mut self, mut tok: Token, interner: &mut Interner) {
        if tok.kind == TokKind::Ident {
            let kw = classify_keyword(interner.resolve(tok.sym));
            tok.kind = kw;
        }
        // Translation Phase 6: concatenate adjacent string literals
        if tok.kind == TokKind::StrLit && self.out_len > 0 && self.out[self.out_len - 1].kind == TokKind::StrLit {
            let prev = self.out[self.out_len - 1];
            let mut merged = [0u8; 512];
            let a = interner.resolve(prev.sym);
            let b = interner.resolve(tok.sym);
            let mut n = 0usize;
            for &ch in a {
                if n < merged.len() {
                    merged[n] = ch;
                    n += 1;
                }
            }
            for &ch in b {
                if n < merged.len() {
                    merged[n] = ch;
                    n += 1;
                }
            }
            let sym = interner.intern(&merged[..n]);
            self.out[self.out_len - 1].sym = sym;
            self.out[self.out_len - 1].int_val = n as i64;
            return;
        }

        if self.out_len < OUT_TOKEN_CAP {
            self.out[self.out_len] = tok;
            self.out_len += 1;
        }
    }

    /// Drain all tokens belonging to the current logical directive line (until next BOL or EOF)
    fn read_directive_line(&mut self) -> ArrayVec<RingItem, 192> {
        let mut line: ArrayVec<RingItem, 192> = ArrayVec::new();
        while let Some(peek) = self.ring.peek_front() {
            if peek.tok.is_bol() {
                break;
            }
            if let Some(it) = self.ring.pop_front() {
                let _ = line.try_push(it);
            }
        }
        line
    }

    fn handle_directive(
        &mut self,
        cond_stack: &mut ArrayVec<CondFrame, 32>,
        active: bool,
        headers: &[(&[u8], &[u8])],
        interner: &mut Interner,
    ) {
        let line = self.read_directive_line();
        if line.is_empty() {
            return; // Null directive `#`
        }
        let dir = line[0].tok;
        if dir.kind != TokKind::Ident {
            return;
        }

        // Conditional directives are processed even inside inactive branches
        if dir.sym == interner.sym_ifdef || dir.sym == interner.sym_ifndef {
            let is_ndef = dir.sym == interner.sym_ifndef;
            let cond = if active && line.len() >= 2 && line[1].tok.kind == TokKind::Ident {
                let defined = self.macros.get(line[1].tok.sym).is_some();
                if is_ndef { !defined } else { defined }
            } else {
                false
            };
            let _ = cond_stack.try_push(CondFrame {
                parent_active: active,
                this_active: active && cond,
                any_taken: active && cond,
            });
            return;
        }

        if dir.sym == interner.sym_if {
            let cond = if active {
                self.stats.if_evals += 1;
                self.eval_if_expr(&line[1..], interner) != 0
            } else {
                false
            };
            let _ = cond_stack.try_push(CondFrame {
                parent_active: active,
                this_active: active && cond,
                any_taken: active && cond,
            });
            return;
        }

        if dir.sym == interner.sym_elif {
            if let Some(top) = cond_stack.last_mut() {
                if top.parent_active && !top.any_taken {
                    self.stats.if_evals += 1;
                    let cond = self.eval_if_expr(&line[1..], interner) != 0;
                    top.this_active = cond;
                    if cond {
                        top.any_taken = true;
                    }
                } else {
                    top.this_active = false;
                }
            }
            return;
        }

        if dir.sym == interner.sym_else {
            if let Some(top) = cond_stack.last_mut() {
                if top.parent_active && !top.any_taken {
                    top.this_active = true;
                    top.any_taken = true;
                } else {
                    top.this_active = false;
                }
            }
            return;
        }

        if dir.sym == interner.sym_endif {
            let _ = cond_stack.pop();
            return;
        }

        if !active {
            return;
        }

        // #define
        if dir.sym == interner.sym_define {
            self.handle_define(&line[1..], interner);
            return;
        }

        // #undef
        if dir.sym == interner.sym_undef {
            if line.len() >= 2 && line[1].tok.kind == TokKind::Ident {
                self.macros.undef(line[1].tok.sym);
            }
            return;
        }

        // #include "header.h"
        if dir.sym == interner.sym_include {
            if line.len() >= 2 && line[1].tok.kind == TokKind::StrLit {
                let hname = interner.resolve(line[1].tok.sym);
                let mut found: Option<&[u8]> = None;
                for &(k, v) in headers {
                    if k == hname {
                        found = Some(v);
                        break;
                    }
                }
                if let Some(hsrc) = found {
                    self.stats.includes += 1;
                    let mut htoks: ArrayVec<RingItem, 1024> = ArrayVec::new();
                    let mut hlex = Lexer::new(hsrc);
                    loop {
                        let t = hlex.next_token(interner);
                        if t.kind == TokKind::Eof {
                            break;
                        }
                        if htoks.try_push(RingItem {
                            tok: t,
                            hide: HideSet::EMPTY,
                        }).is_err() {
                            break;
                        }
                    }
                    self.ring.prepend_slice(&htoks);
                }
            }
            return;
        }

        if dir.sym == interner.sym_error {
            self.stats.errors += 1;
        }
        // #pragma / #line are ignored cleanly
    }

    fn handle_define(&mut self, rest: &[RingItem], interner: &Interner) {
        if rest.is_empty() || rest[0].tok.kind != TokKind::Ident {
            return;
        }
        let name = rest[0].tok.sym;
        let mut idx = 1usize;
        let mut is_func = false;
        let mut is_variadic = false;
        let mut params: ArrayVec<SymId, MAX_MACRO_PARAMS> = ArrayVec::new();

        // Function-like macro iff '(' immediately follows name with NO leading whitespace!
        if idx < rest.len() && rest[idx].tok.kind == TokKind::LParen && !rest[idx].tok.has_space() {
            is_func = true;
            idx += 1;
            while idx < rest.len() && rest[idx].tok.kind != TokKind::RParen {
                match rest[idx].tok.kind {
                    TokKind::Ellipsis => {
                        is_variadic = true;
                        idx += 1;
                    }
                    TokKind::Ident => {
                        let _ = params.try_push(rest[idx].tok.sym);
                        idx += 1;
                    }
                    TokKind::Comma => {
                        idx += 1;
                    }
                    _ => {
                        idx += 1;
                    }
                }
            }
            if idx < rest.len() && rest[idx].tok.kind == TokKind::RParen {
                idx += 1;
            }
        }

        let mut body: ArrayVec<Token, 192> = ArrayVec::new();
        while idx < rest.len() {
            let _ = body.try_push(rest[idx].tok);
            idx += 1;
        }

        let _ = interner;
        self.macros.define(name, is_func, is_variadic, &params, &body);
    }

    /// Try to expand an identifier token (handles built-ins, object-like, and function-like macros)
    fn try_expand(&mut self, item: RingItem, interner: &mut Interner) -> bool {
        let sym = item.tok.sym;

        // Built-in dynamic macros
        if sym == interner.sym_dunder_line {
            self.stats.expansions += 1;
            let mut buf = [0u8; 20];
            let s = fmt_i64(item.tok.line as i64, &mut buf);
            let t = Token {
                kind: TokKind::IntLit,
                flags: item.tok.flags | TokFlags::GENERATED,
                line: item.tok.line,
                sym: interner.intern(s),
                int_val: item.tok.line as i64,
            };
            self.ring.push_front(RingItem { tok: t, hide: item.hide });
            return true;
        }
        if sym == interner.sym_dunder_counter {
            self.stats.expansions += 1;
            let val = self.counter_val;
            self.counter_val += 1;
            let mut buf = [0u8; 20];
            let s = fmt_i64(val, &mut buf);
            let t = Token {
                kind: TokKind::IntLit,
                flags: item.tok.flags | TokFlags::GENERATED,
                line: item.tok.line,
                sym: interner.intern(s),
                int_val: val,
            };
            self.ring.push_front(RingItem { tok: t, hide: item.hide });
            return true;
        }
        if sym == interner.sym_stdc_version {
            self.stats.expansions += 1;
            let t = Token {
                kind: TokKind::IntLit,
                flags: item.tok.flags | TokFlags::GENERATED,
                line: item.tok.line,
                sym: interner.intern(b"199901L"),
                int_val: 199901,
            };
            self.ring.push_front(RingItem { tok: t, hide: item.hide });
            return true;
        }

        if item.hide.contains(sym) {
            return false;
        }

        let def = match self.macros.get(sym) {
            Some(d) => d,
            None => return false,
        };

        if !def.is_func {
            self.stats.expansions += 1;
            let mut new_hide = item.hide;
            new_hide.insert(sym);
            let expanded = self.substitute_body(&def, &[], &[], new_hide, item.tok.line, interner);
            self.ring.prepend_slice(&expanded);
            return true;
        }

        // Function-like macro requires '(' as next token in ring
        match self.ring.peek_front() {
            Some(next) if next.tok.kind == TokKind::LParen => {
                let _ = self.ring.pop_front(); // consume '('
            }
            _ => return false,
        }

        // Parse comma-separated macro arguments respecting nested parentheses
        let mut args_raw: ArrayVec<ArrayVec<RingItem, 64>, MAX_MACRO_PARAMS> = ArrayVec::new();
        let mut va_raw: ArrayVec<RingItem, 96> = ArrayVec::new();
        let mut cur_arg: ArrayVec<RingItem, 64> = ArrayVec::new();
        let mut depth = 0u32;
        let mut closing_hide = HideSet::EMPTY;
        let mut seen_any_in_parens = false;

        while let Some(tok_item) = self.ring.pop_front() {
            if tok_item.tok.kind == TokKind::RParen && depth == 0 {
                closing_hide = tok_item.hide;
                break;
            }
            seen_any_in_parens = true;
            if tok_item.tok.kind == TokKind::LParen {
                depth += 1;
                if def.is_variadic && args_raw.len() >= def.param_count as usize {
                    let _ = va_raw.try_push(tok_item);
                } else {
                    let _ = cur_arg.try_push(tok_item);
                }
            } else if tok_item.tok.kind == TokKind::RParen {
                depth -= 1;
                if def.is_variadic && args_raw.len() >= def.param_count as usize {
                    let _ = va_raw.try_push(tok_item);
                } else {
                    let _ = cur_arg.try_push(tok_item);
                }
            } else if tok_item.tok.kind == TokKind::Comma && depth == 0 {
                if def.is_variadic && args_raw.len() >= def.param_count as usize {
                    let _ = va_raw.try_push(tok_item);
                } else {
                    let _ = args_raw.try_push(cur_arg);
                    cur_arg = ArrayVec::new();
                }
            } else if def.is_variadic && args_raw.len() >= def.param_count as usize {
                let _ = va_raw.try_push(tok_item);
            } else {
                let _ = cur_arg.try_push(tok_item);
            }
        }

        if seen_any_in_parens || def.param_count > 0 {
            if args_raw.len() < def.param_count as usize {
                let _ = args_raw.try_push(cur_arg);
            }
        }

        self.stats.expansions += 1;
        let mut new_hide = item.hide.union_with(&closing_hide);
        new_hide.insert(sym);

        let expanded = self.substitute_body(&def, &args_raw, &va_raw, new_hide, item.tok.line, interner);
        self.ring.prepend_slice(&expanded);
        true
    }

    /// Expand a macro argument slice completely (C99 §6.10.3.1 argument prescan)
    fn prescan_arg(
        &mut self,
        raw: &[RingItem],
        interner: &mut Interner,
    ) -> ArrayVec<RingItem, 128> {
        // Save current ring tail? Simpler & cleaner: run expansion on a small local work queue!
        // Because macro arguments are small, we use a small stack-allocated VecDeque-like buffer.
        let mut work: ArrayVec<RingItem, 192> = ArrayVec::new();
        for &it in raw {
            let _ = work.try_push(it);
        }
        let mut out: ArrayVec<RingItem, 128> = ArrayVec::new();
        let mut cursor = 0usize;
        let mut guard = 0usize;

        while cursor < work.len() && guard < 256 {
            guard += 1;
            let it = work[cursor];
            cursor += 1;

            if it.tok.kind == TokKind::Ident && !it.hide.contains(it.tok.sym) {
                if let Some(def) = self.macros.get(it.tok.sym) {
                    if !def.is_func {
                        self.stats.expansions += 1;
                        let mut h = it.hide;
                        h.insert(it.tok.sym);
                        let sub = self.substitute_body(&def, &[], &[], h, it.tok.line, interner);
                        // Rebuild work = sub + work[cursor..]
                        let mut next_work: ArrayVec<RingItem, 192> = ArrayVec::new();
                        for &s in &sub {
                            let _ = next_work.try_push(s);
                        }
                        for &rem in &work[cursor..] {
                            let _ = next_work.try_push(rem);
                        }
                        work = next_work;
                        cursor = 0;
                        continue;
                    } else if cursor < work.len() && work[cursor].tok.kind == TokKind::LParen {
                        // Function-like macro inside argument
                        cursor += 1; // skip '('
                        let mut sub_args: ArrayVec<ArrayVec<RingItem, 64>, MAX_MACRO_PARAMS> = ArrayVec::new();
                        let mut sub_va: ArrayVec<RingItem, 96> = ArrayVec::new();
                        let mut cur: ArrayVec<RingItem, 64> = ArrayVec::new();
                        let mut depth = 0u32;
                        let mut close_hide = HideSet::EMPTY;
                        let mut any = false;
                        while cursor < work.len() {
                            let w = work[cursor];
                            cursor += 1;
                            if w.tok.kind == TokKind::RParen && depth == 0 {
                                close_hide = w.hide;
                                break;
                            }
                            any = true;
                            if w.tok.kind == TokKind::LParen {
                                depth += 1;
                                if def.is_variadic && sub_args.len() >= def.param_count as usize {
                                    let _ = sub_va.try_push(w);
                                } else {
                                    let _ = cur.try_push(w);
                                }
                            } else if w.tok.kind == TokKind::RParen {
                                depth -= 1;
                                if def.is_variadic && sub_args.len() >= def.param_count as usize {
                                    let _ = sub_va.try_push(w);
                                } else {
                                    let _ = cur.try_push(w);
                                }
                            } else if w.tok.kind == TokKind::Comma && depth == 0 {
                                if def.is_variadic && sub_args.len() >= def.param_count as usize {
                                    let _ = sub_va.try_push(w);
                                } else {
                                    let _ = sub_args.try_push(cur);
                                    cur = ArrayVec::new();
                                }
                            } else if def.is_variadic && sub_args.len() >= def.param_count as usize {
                                let _ = sub_va.try_push(w);
                            } else {
                                let _ = cur.try_push(w);
                            }
                        }
                        if (any || def.param_count > 0) && sub_args.len() < def.param_count as usize {
                            let _ = sub_args.try_push(cur);
                        }
                        self.stats.expansions += 1;
                        let mut h = it.hide.union_with(&close_hide);
                        h.insert(it.tok.sym);
                        let sub = self.substitute_body(&def, &sub_args, &sub_va, h, it.tok.line, interner);
                        let mut next_work: ArrayVec<RingItem, 192> = ArrayVec::new();
                        for &s in &sub {
                            let _ = next_work.try_push(s);
                        }
                        for &rem in &work[cursor..] {
                            let _ = next_work.try_push(rem);
                        }
                        work = next_work;
                        cursor = 0;
                        continue;
                    }
                }
            }
            let _ = out.try_push(it);
        }
        out
    }

    /// Perform parameter substitution, `#` stringification, and `##` token pasting
    fn substitute_body(
        &mut self,
        def: &MacroDef,
        args_raw: &[ArrayVec<RingItem, 64>],
        va_raw: &[RingItem],
        new_hide: HideSet,
        call_line: u32,
        interner: &mut Interner,
    ) -> ArrayVec<RingItem, 192> {
        let mut body_copy: ArrayVec<Token, 192> = ArrayVec::new();
        for &t in self.macros.body_slice(def) {
            let _ = body_copy.try_push(t);
        }

        let mut out: ArrayVec<RingItem, 192> = ArrayVec::new();
        let mut i = 0usize;

        while i < body_copy.len() {
            let tok = body_copy[i];

            // Stringification: `# param` or `# __VA_ARGS__`
            if def.is_func && tok.kind == TokKind::Hash && i + 1 < body_copy.len() {
                let next = body_copy[i + 1];
                if next.kind == TokKind::Ident {
                    if let Some(pidx) = def.find_param(next.sym) {
                        let raw = if pidx < args_raw.len() { &args_raw[pidx][..] } else { &[] };
                        let s_tok = self.stringify_tokens(raw, call_line, interner);
                        self.stats.stringifies += 1;
                        let _ = out.try_push(RingItem { tok: s_tok, hide: new_hide });
                        i += 2;
                        continue;
                    } else if def.is_variadic && next.sym == interner.sym_va_args {
                        let s_tok = self.stringify_tokens(va_raw, call_line, interner);
                        self.stats.stringifies += 1;
                        let _ = out.try_push(RingItem { tok: s_tok, hide: new_hide });
                        i += 2;
                        continue;
                    }
                }
            }

            // Token pasting: `lhs ## rhs`
            if tok.kind == TokKind::HashHash {
                if i + 1 < body_copy.len() {
                    let rhs_tok = body_copy[i + 1];
                    i += 2;
                    // Expand rhs raw if it's a parameter
                    let mut rhs_items: ArrayVec<RingItem, 64> = ArrayVec::new();
                    if def.is_func && rhs_tok.kind == TokKind::Ident {
                        if let Some(pidx) = def.find_param(rhs_tok.sym) {
                            if pidx < args_raw.len() {
                                for &a in &args_raw[pidx] {
                                    let _ = rhs_items.try_push(a);
                                }
                            }
                        } else if def.is_variadic && rhs_tok.sym == interner.sym_va_args {
                            for &a in va_raw {
                                let _ = rhs_items.try_push(a);
                            }
                        } else {
                            let _ = rhs_items.try_push(RingItem { tok: rhs_tok, hide: new_hide });
                        }
                    } else {
                        let _ = rhs_items.try_push(RingItem { tok: rhs_tok, hide: new_hide });
                    }

                    if let (Some(lhs_item), Some(first_rhs)) = (out.pop(), rhs_items.first().copied()) {
                        let pasted = self.paste_tokens(lhs_item.tok, first_rhs.tok, call_line, interner);
                        self.stats.pastes += 1;
                        let _ = out.try_push(RingItem { tok: pasted, hide: new_hide });
                        for &extra in &rhs_items[1..] {
                            let _ = out.try_push(RingItem {
                                tok: extra.tok,
                                hide: extra.hide.union_with(&new_hide),
                            });
                        }
                    } else if let Some(first_rhs) = rhs_items.first().copied() {
                        let _ = out.try_push(RingItem { tok: first_rhs.tok, hide: new_hide });
                    }
                } else {
                    i += 1;
                }
                continue;
            }

            // Check if next token is `##` (if so, substitute parameter RAW without prescan!)
            let next_is_paste = i + 1 < body_copy.len() && body_copy[i + 1].kind == TokKind::HashHash;

            if def.is_func && tok.kind == TokKind::Ident {
                if let Some(pidx) = def.find_param(tok.sym) {
                    let raw = if pidx < args_raw.len() { &args_raw[pidx][..] } else { &[] };
                    if next_is_paste {
                        for &a in raw {
                            let _ = out.try_push(RingItem {
                                tok: a.tok,
                                hide: a.hide.union_with(&new_hide),
                            });
                        }
                    } else {
                        let expanded = self.prescan_arg(raw, interner);
                        for &a in &expanded {
                            let _ = out.try_push(RingItem {
                                tok: a.tok,
                                hide: a.hide.union_with(&new_hide),
                            });
                        }
                    }
                    i += 1;
                    continue;
                } else if def.is_variadic && tok.sym == interner.sym_va_args {
                    if next_is_paste {
                        for &a in va_raw {
                            let _ = out.try_push(RingItem {
                                tok: a.tok,
                                hide: a.hide.union_with(&new_hide),
                            });
                        }
                    } else {
                        let expanded = self.prescan_arg(va_raw, interner);
                        for &a in &expanded {
                            let _ = out.try_push(RingItem {
                                tok: a.tok,
                                hide: a.hide.union_with(&new_hide),
                            });
                        }
                    }
                    i += 1;
                    continue;
                }
            }

            let mut t = tok;
            t.line = call_line;
            let _ = out.try_push(RingItem { tok: t, hide: new_hide });
            i += 1;
        }

        out
    }

    fn stringify_tokens(&self, toks: &[RingItem], line: u32, interner: &mut Interner) -> Token {
        let mut buf = [0u8; 256];
        let mut n = 0usize;
        for (idx, it) in toks.iter().enumerate() {
            if idx > 0 && it.tok.has_space() && n < buf.len() {
                buf[n] = b' ';
                n += 1;
            }
            let text = self.token_spelling(&it.tok, interner);
            for &ch in text {
                if n < buf.len() {
                    buf[n] = ch;
                    n += 1;
                }
            }
        }
        let sym = interner.intern(&buf[..n]);
        Token {
            kind: TokKind::StrLit,
            flags: TokFlags::GENERATED,
            line,
            sym,
            int_val: n as i64,
        }
    }

    fn paste_tokens(&self, lhs: Token, rhs: Token, line: u32, interner: &mut Interner) -> Token {
        let mut buf = [0u8; 128];
        let mut n = 0usize;
        for &ch in self.token_spelling(&lhs, interner) {
            if n < buf.len() {
                buf[n] = ch;
                n += 1;
            }
        }
        for &ch in self.token_spelling(&rhs, interner) {
            if n < buf.len() {
                buf[n] = ch;
                n += 1;
            }
        }
        let mut lex = Lexer::new(&buf[..n]);
        let mut pasted = lex.next_token(interner);
        pasted.line = line;
        pasted.flags = (lhs.flags & TokFlags::LEADING_SPACE) | TokFlags::GENERATED;
        pasted
    }

    fn token_spelling<'a>(&self, tok: &Token, interner: &'a Interner) -> &'a [u8] {
        match tok.kind {
            TokKind::Ident | TokKind::IntLit | TokKind::FloatLit | TokKind::StrLit => {
                interner.resolve(tok.sym)
            }
            _ => punct_text(tok.kind),
        }
    }

    /// Evaluate a `#if` / `#elif` integer constant expression:
    /// 1. Resolve `defined(X)` and `defined X` before macro expansion
    /// 2. Macro-expand remaining identifiers
    /// 3. Replace remaining unknown identifiers with 0
    /// 4. Evaluate full C99 constant expression hierarchy over i64
    fn eval_if_expr(&mut self, raw: &[RingItem], interner: &mut Interner) -> i64 {
        let mut resolved: ArrayVec<RingItem, 192> = ArrayVec::new();
        let mut i = 0usize;
        while i < raw.len() {
            let it = raw[i];
            if it.tok.kind == TokKind::Ident && it.tok.sym == interner.sym_defined {
                i += 1;
                let mut has_paren = false;
                if i < raw.len() && raw[i].tok.kind == TokKind::LParen {
                    has_paren = true;
                    i += 1;
                }
                let is_def = if i < raw.len() && raw[i].tok.kind == TokKind::Ident {
                    let sym = raw[i].tok.sym;
                    i += 1;
                    self.macros.get(sym).is_some()
                } else {
                    false
                };
                if has_paren && i < raw.len() && raw[i].tok.kind == TokKind::RParen {
                    i += 1;
                }
                let _ = resolved.try_push(RingItem {
                    tok: Token {
                        kind: TokKind::IntLit,
                        flags: TokFlags::GENERATED,
                        line: it.tok.line,
                        sym: SYM_NONE,
                        int_val: if is_def { 1 } else { 0 },
                    },
                    hide: HideSet::EMPTY,
                });
                continue;
            }
            let _ = resolved.try_push(it);
            i += 1;
        }

        let expanded = self.prescan_arg(&resolved, interner);
        let mut toks: ArrayVec<Token, 192> = ArrayVec::new();
        for it in expanded {
            let mut t = it.tok;
            if t.kind == TokKind::Ident {
                // C99 §6.10.1p4: remaining identifiers evaluate to 0
                t.kind = TokKind::IntLit;
                t.int_val = 0;
            }
            let _ = toks.try_push(t);
        }

        let mut eval = IfExprEval { toks: &toks, pos: 0 };
        eval.parse_ternary()
    }
}

struct IfExprEval<'a> {
    toks: &'a [Token],
    pos: usize,
}

impl<'a> IfExprEval<'a> {
    fn peek(&self) -> TokKind {
        self.toks.get(self.pos).map_or(TokKind::Eof, |t| t.kind)
    }

    fn bump(&mut self) -> Token {
        if self.pos < self.toks.len() {
            let t = self.toks[self.pos];
            self.pos += 1;
            t
        } else {
            Token::EOF
        }
    }

    fn parse_ternary(&mut self) -> i64 {
        let cond = self.parse_or();
        if self.peek() == TokKind::Question {
            self.bump();
            let then_v = self.parse_ternary();
            if self.peek() == TokKind::Colon {
                self.bump();
            }
            let else_v = self.parse_ternary();
            if cond != 0 { then_v } else { else_v }
        } else {
            cond
        }
    }

    fn parse_or(&mut self) -> i64 {
        let mut lhs = self.parse_and();
        while self.peek() == TokKind::OrOr {
            self.bump();
            let rhs = self.parse_and();
            lhs = if lhs != 0 || rhs != 0 { 1 } else { 0 };
        }
        lhs
    }

    fn parse_and(&mut self) -> i64 {
        let mut lhs = self.parse_bitor();
        while self.peek() == TokKind::AndAnd {
            self.bump();
            let rhs = self.parse_bitor();
            lhs = if lhs != 0 && rhs != 0 { 1 } else { 0 };
        }
        lhs
    }

    fn parse_bitor(&mut self) -> i64 {
        let mut lhs = self.parse_bitxor();
        while self.peek() == TokKind::Pipe {
            self.bump();
            lhs |= self.parse_bitxor();
        }
        lhs
    }

    fn parse_bitxor(&mut self) -> i64 {
        let mut lhs = self.parse_bitand();
        while self.peek() == TokKind::Caret {
            self.bump();
            lhs ^= self.parse_bitand();
        }
        lhs
    }

    fn parse_bitand(&mut self) -> i64 {
        let mut lhs = self.parse_eq();
        while self.peek() == TokKind::Amp {
            self.bump();
            lhs &= self.parse_eq();
        }
        lhs
    }

    fn parse_eq(&mut self) -> i64 {
        let mut lhs = self.parse_rel();
        loop {
            match self.peek() {
                TokKind::EqEq => { self.bump(); lhs = i64::from(lhs == self.parse_rel()); }
                TokKind::NotEq => { self.bump(); lhs = i64::from(lhs != self.parse_rel()); }
                _ => break,
            }
        }
        lhs
    }

    fn parse_rel(&mut self) -> i64 {
        let mut lhs = self.parse_shift();
        loop {
            match self.peek() {
                TokKind::Lt => { self.bump(); lhs = i64::from(lhs < self.parse_shift()); }
                TokKind::Le => { self.bump(); lhs = i64::from(lhs <= self.parse_shift()); }
                TokKind::Gt => { self.bump(); lhs = i64::from(lhs > self.parse_shift()); }
                TokKind::Ge => { self.bump(); lhs = i64::from(lhs >= self.parse_shift()); }
                _ => break,
            }
        }
        lhs
    }

    fn parse_shift(&mut self) -> i64 {
        let mut lhs = self.parse_add();
        loop {
            match self.peek() {
                TokKind::Shl => {
                    self.bump();
                    let r = (self.parse_add() as u32) & 63;
                    lhs = lhs.wrapping_shl(r);
                }
                TokKind::Shr => {
                    self.bump();
                    let r = (self.parse_add() as u32) & 63;
                    lhs = lhs.wrapping_shr(r);
                }
                _ => break,
            }
        }
        lhs
    }

    fn parse_add(&mut self) -> i64 {
        let mut lhs = self.parse_mul();
        loop {
            match self.peek() {
                TokKind::Plus => { self.bump(); lhs = lhs.wrapping_add(self.parse_mul()); }
                TokKind::Minus => { self.bump(); lhs = lhs.wrapping_sub(self.parse_mul()); }
                _ => break,
            }
        }
        lhs
    }

    fn parse_mul(&mut self) -> i64 {
        let mut lhs = self.parse_unary();
        loop {
            match self.peek() {
                TokKind::Star => { self.bump(); lhs = lhs.wrapping_mul(self.parse_unary()); }
                TokKind::Slash => {
                    self.bump();
                    let r = self.parse_unary();
                    lhs = if r != 0 { lhs.wrapping_div(r) } else { 0 };
                }
                TokKind::Percent => {
                    self.bump();
                    let r = self.parse_unary();
                    lhs = if r != 0 { lhs.wrapping_rem(r) } else { 0 };
                }
                _ => break,
            }
        }
        lhs
    }

    fn parse_unary(&mut self) -> i64 {
        match self.peek() {
            TokKind::Plus => { self.bump(); self.parse_unary() }
            TokKind::Minus => { self.bump(); self.parse_unary().wrapping_neg() }
            TokKind::Bang => { self.bump(); i64::from(self.parse_unary() == 0) }
            TokKind::Tilde => { self.bump(); !self.parse_unary() }
            TokKind::LParen => {
                self.bump();
                let v = self.parse_ternary();
                if self.peek() == TokKind::RParen {
                    self.bump();
                }
                v
            }
            TokKind::IntLit | TokKind::CharLit => self.bump().int_val,
            _ => {
                self.bump();
                0
            }
        }
    }
}

fn fmt_i64(v: i64, buf: &mut [u8; 20]) -> &[u8] {
    if v == 0 {
        buf[0] = b'0';
        return &buf[..1];
    }
    let neg = v < 0;
    let mut u = if neg { v.wrapping_neg() as u64 } else { v as u64 };
    let mut idx = buf.len();
    while u > 0 {
        idx -= 1;
        buf[idx] = b'0' + (u % 10) as u8;
        u /= 10;
    }
    if neg {
        idx -= 1;
        buf[idx] = b'-';
    }
    let _ = v;
    &buf[idx..]
}
