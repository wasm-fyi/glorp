use alloc::collections::BTreeMap;
use alloc::vec::Vec;
use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64;

use crate::compiler::{
    codegen_module, extract_signatures, parse_module, typecheck_ast, AstModule, CodegenObject,
    ModuleSignatures, TypedModule,
};
use crate::lexer_simd::{lex_source_simd, TokKind};

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum QueryKey {
    SourceText(u16),
    CompilerFlags,
    LexTokens(u16),
    ParseAst(u16),
    ItemSignatures(u16),
    TypecheckMod(u16),
    CodegenMod(u16),
    LinkProgram,
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
pub enum Durability {
    Low = 0,
    Medium = 1,
    High = 2,
}

#[derive(Clone, PartialEq, Eq)]
pub enum QueryValue {
    Bytes(Vec<u8>),
    Flags(u8),
    Tokens(Vec<TokKind>),
    Ast(AstModule),
    Sigs(ModuleSignatures),
    Typed(TypedModule),
    Obj(CodegenObject),
    LinkHash(u64),
}

impl QueryValue {
    fn compute_hash(&self) -> u64 {
        match self {
            QueryValue::Bytes(b) => xxh3_64(b),
            QueryValue::Flags(f) => xxh3_64(&[*f]),
            QueryValue::Tokens(toks) => {
                let mut tmp = Vec::with_capacity(toks.len() * 5);
                for t in toks {
                    match t {
                        TokKind::KwImport => tmp.push(1),
                        TokKind::KwFn => tmp.push(2),
                        TokKind::KwLet => tmp.push(3),
                        TokKind::KwReturn => tmp.push(4),
                        TokKind::Ident(id) => { tmp.push(5); tmp.extend_from_slice(&id.to_le_bytes()); }
                        TokKind::Num(n) => { tmp.push(6); tmp.extend_from_slice(&n.to_le_bytes()); }
                        TokKind::LParen => tmp.push(7),
                        TokKind::RParen => tmp.push(8),
                        TokKind::LBrace => tmp.push(9),
                        TokKind::RBrace => tmp.push(10),
                        TokKind::Comma => tmp.push(11),
                        TokKind::Colon => tmp.push(12),
                        TokKind::Semi => tmp.push(13),
                        TokKind::Eq => tmp.push(14),
                        TokKind::Plus => tmp.push(15),
                        TokKind::Minus => tmp.push(16),
                        TokKind::Star => tmp.push(17),
                        TokKind::Arrow => tmp.push(18),
                    }
                }
                xxh3_64(&tmp)
            }
            QueryValue::Ast(a) => {
                let mut tmp = Vec::with_capacity(64);
                for &im in &a.imports {
                    tmp.extend_from_slice(&im.to_le_bytes());
                }
                for f in &a.funcs {
                    tmp.extend_from_slice(&f.sym.to_le_bytes());
                    tmp.push(f.params.len() as u8);
                    tmp.extend_from_slice(&(f.stmts.len() as u16).to_le_bytes());
                    tmp.extend_from_slice(&(f.exprs.len() as u16).to_le_bytes());
                    tmp.extend_from_slice(&(f.ret_expr as u16).to_le_bytes());
                }
                xxh3_64(&tmp)
            }
            QueryValue::Sigs(s) => {
                let mut tmp = Vec::with_capacity(s.sigs.len() * 5);
                for sg in &s.sigs {
                    tmp.extend_from_slice(&sg.sym.to_le_bytes());
                    tmp.push(sg.arity);
                }
                xxh3_64(&tmp)
            }
            QueryValue::Typed(t) => t.type_hash ^ (t.error_count as u64),
            QueryValue::Obj(o) => o.obj_hash,
            QueryValue::LinkHash(h) => *h,
        }
    }
}

#[derive(Clone)]
pub struct MemoEntry {
    pub value: QueryValue,
    pub value_hash: u64,
    pub verified_at: u32,
    pub changed_at: u32,
    pub durability: Durability,
    pub deps: SmallVec<[QueryKey; 8]>,
}

struct ActiveFrame {
    deps: SmallVec<[QueryKey; 8]>,
    min_durability: Durability,
}

#[derive(Default, Clone, Copy)]
pub struct SalsaStats {
    pub cache_hits: u32,
    pub durability_skips: u32,
    pub early_cutoffs: u32,
    pub recomputes: u32,
    pub dep_checks: u32,
}

pub struct SalsaDb {
    pub current_rev: u32,
    pub last_changed_at: [u32; 3],
    pub num_modules: u16,
    pub memos: BTreeMap<QueryKey, MemoEntry>,
    active_stack: Vec<ActiveFrame>,
    pub stats: SalsaStats,
}

impl SalsaDb {
    pub fn new(num_modules: u16) -> Self {
        Self {
            current_rev: 1,
            last_changed_at: [1, 1, 1],
            num_modules,
            memos: BTreeMap::new(),
            active_stack: Vec::new(),
            stats: SalsaStats::default(),
        }
    }

    pub fn set_source(&mut self, file_id: u16, bytes: Vec<u8>, dur: Durability) {
        self.current_rev += 1;
        let rev = self.current_rev;
        for d in 0..=(dur as usize) {
            self.last_changed_at[d] = rev;
        }
        let val = QueryValue::Bytes(bytes);
        let h = val.compute_hash();
        let key = QueryKey::SourceText(file_id);
        let changed = match self.memos.get(&key) {
            Some(old) if old.value_hash == h && old.value == val => old.changed_at,
            _ => rev,
        };
        self.memos.insert(
            key,
            MemoEntry {
                value: val,
                value_hash: h,
                verified_at: rev,
                changed_at: changed,
                durability: dur,
                deps: SmallVec::new(),
            },
        );
    }

    pub fn set_flags(&mut self, opt_level: u8) {
        self.current_rev += 1;
        let rev = self.current_rev;
        for d in 0..=2 {
            self.last_changed_at[d] = rev;
        }
        let val = QueryValue::Flags(opt_level);
        let h = val.compute_hash();
        let key = QueryKey::CompilerFlags;
        let changed = match self.memos.get(&key) {
            Some(old) if old.value_hash == h && old.value == val => old.changed_at,
            _ => rev,
        };
        self.memos.insert(
            key,
            MemoEntry {
                value: val,
                value_hash: h,
                verified_at: rev,
                changed_at: changed,
                durability: Durability::High,
                deps: SmallVec::new(),
            },
        );
    }

    fn record_dep(&mut self, key: QueryKey, dur: Durability) {
        if let Some(top) = self.active_stack.last_mut() {
            if !top.deps.contains(&key) {
                top.deps.push(key);
            }
            if dur < top.min_durability {
                top.min_durability = dur;
            }
        }
    }

    /// Red-green verification: returns true if `key`'s value is still valid at `current_rev`.
    fn try_verify_green(&mut self, key: QueryKey) -> bool {
        let rev = self.current_rev;
        let (verified_at, durability, deps) = match self.memos.get(&key) {
            Some(e) => {
                if e.verified_at >= rev {
                    self.stats.cache_hits += 1;
                    return true;
                }
                if self.last_changed_at[e.durability as usize] <= e.verified_at {
                    // Durability shortcut: no input at >= this durability changed since verified_at!
                    self.stats.durability_skips += 1;
                    if let Some(m) = self.memos.get_mut(&key) {
                        m.verified_at = rev;
                    }
                    return true;
                }
                (e.verified_at, e.durability, e.deps.clone())
            }
            None => return false,
        };

        // Inputs cannot be stale past verified_at unless overwritten; if no deps, treat as valid
        if matches!(key, QueryKey::SourceText(_) | QueryKey::CompilerFlags) {
            if let Some(m) = self.memos.get_mut(&key) {
                m.verified_at = rev;
            }
            return true;
        }

        let mut any_changed = false;
        for dep in &deps {
            self.stats.dep_checks += 1;
            let dep_changed_at = self.ensure_computed(*dep);
            if dep_changed_at > verified_at {
                any_changed = true;
                break;
            }
        }

        if !any_changed {
            let _ = durability;
            if let Some(m) = self.memos.get_mut(&key) {
                m.verified_at = rev;
            }
            self.stats.cache_hits += 1;
            return true;
        }

        false
    }

    fn ensure_computed(&mut self, key: QueryKey) -> u32 {
        if self.try_verify_green(key) {
            return self.memos.get(&key).map(|m| m.changed_at).unwrap_or(self.current_rev);
        }

        self.stats.recomputes += 1;
        self.active_stack.push(ActiveFrame {
            deps: SmallVec::new(),
            min_durability: Durability::High,
        });

        let new_val = self.execute_query(key);
        let frame = self.active_stack.pop().unwrap();
        let rev = self.current_rev;
        let new_hash = new_val.compute_hash();

        let changed_at = match self.memos.get(&key) {
            Some(old) if old.value_hash == new_hash && old.value == new_val => {
                // Early cutoff! Recomputed value equals previous memoized value.
                self.stats.early_cutoffs += 1;
                old.changed_at
            }
            _ => rev,
        };

        self.memos.insert(
            key,
            MemoEntry {
                value: new_val,
                value_hash: new_hash,
                verified_at: rev,
                changed_at,
                durability: frame.min_durability,
                deps: frame.deps,
            },
        );

        changed_at
    }

    pub fn fetch(&mut self, key: QueryKey) -> QueryValue {
        let _ = self.ensure_computed(key);
        let entry = self.memos.get(&key).unwrap();
        let dur = entry.durability;
        let val = entry.value.clone();
        self.record_dep(key, dur);
        val
    }

    fn execute_query(&mut self, key: QueryKey) -> QueryValue {
        match key {
            QueryKey::SourceText(_) | QueryKey::CompilerFlags => {
                self.memos.get(&key).unwrap().value.clone()
            }
            QueryKey::LexTokens(fid) => {
                let bytes = match self.fetch(QueryKey::SourceText(fid)) {
                    QueryValue::Bytes(b) => b,
                    _ => Vec::new(),
                };
                QueryValue::Tokens(lex_source_simd(&bytes))
            }
            QueryKey::ParseAst(fid) => {
                let toks = match self.fetch(QueryKey::LexTokens(fid)) {
                    QueryValue::Tokens(t) => t,
                    _ => Vec::new(),
                };
                QueryValue::Ast(parse_module(&toks))
            }
            QueryKey::ItemSignatures(fid) => {
                let ast = match self.fetch(QueryKey::ParseAst(fid)) {
                    QueryValue::Ast(a) => a,
                    _ => AstModule { imports: Vec::new(), funcs: Vec::new() },
                };
                QueryValue::Sigs(extract_signatures(&ast))
            }
            QueryKey::TypecheckMod(fid) => {
                let ast = match self.fetch(QueryKey::ParseAst(fid)) {
                    QueryValue::Ast(a) => a,
                    _ => AstModule { imports: Vec::new(), funcs: Vec::new() },
                };
                let mut imp_sigs = Vec::with_capacity(ast.imports.len());
                for &imp_id in &ast.imports {
                    if let QueryValue::Sigs(s) = self.fetch(QueryKey::ItemSignatures(imp_id)) {
                        imp_sigs.push(s);
                    }
                }
                QueryValue::Typed(typecheck_ast(&ast, &imp_sigs))
            }
            QueryKey::CodegenMod(fid) => {
                let ast = match self.fetch(QueryKey::ParseAst(fid)) {
                    QueryValue::Ast(a) => a,
                    _ => AstModule { imports: Vec::new(), funcs: Vec::new() },
                };
                let typed = match self.fetch(QueryKey::TypecheckMod(fid)) {
                    QueryValue::Typed(t) => t,
                    _ => TypedModule { error_count: 1, type_hash: 0, checked_ops: 0 },
                };
                let opt = match self.fetch(QueryKey::CompilerFlags) {
                    QueryValue::Flags(f) => f,
                    _ => 1,
                };
                QueryValue::Obj(codegen_module(&ast, &typed, opt))
            }
            QueryKey::LinkProgram => {
                let mut acc = Vec::with_capacity(self.num_modules as usize * 8);
                for fid in 0..self.num_modules {
                    if let QueryValue::Obj(obj) = self.fetch(QueryKey::CodegenMod(fid)) {
                        acc.extend_from_slice(&obj.obj_hash.to_le_bytes());
                    }
                }
                QueryValue::LinkHash(xxh3_64(&acc))
            }
        }
    }

    pub fn link_program(&mut self) -> u64 {
        match self.fetch(QueryKey::LinkProgram) {
            QueryValue::LinkHash(h) => h,
            _ => 0,
        }
    }
}
