use alloc::vec::Vec;
use crate::lexer_simd::TokKind;
use xxhash_rust::xxh3::xxh3_64;

#[derive(Clone, PartialEq, Eq)]
pub enum Expr {
    Num(i32),
    Var(u32),
    BinOp(u8, usize, usize), // op: 0=add, 1=sub, 2=mul
    Call(u32, Vec<usize>),
}

#[derive(Clone, PartialEq, Eq)]
pub struct Stmt {
    pub var_sym: u32,
    pub expr_idx: usize,
}

#[derive(Clone, PartialEq, Eq)]
pub struct FnAst {
    pub sym: u32,
    pub params: Vec<u32>,
    pub exprs: Vec<Expr>,
    pub stmts: Vec<Stmt>,
    pub ret_expr: usize,
}

#[derive(Clone, PartialEq, Eq)]
pub struct AstModule {
    pub imports: Vec<u16>,
    pub funcs: Vec<FnAst>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct FnSig {
    pub sym: u32,
    pub arity: u8,
}

#[derive(Clone, PartialEq, Eq)]
pub struct ModuleSignatures {
    pub sigs: Vec<FnSig>,
}

#[derive(Clone, PartialEq, Eq)]
pub struct TypedModule {
    pub error_count: u32,
    pub type_hash: u64,
    pub checked_ops: u32,
}

#[derive(Clone, PartialEq, Eq)]
pub struct CodegenObject {
    pub code_bytes: Vec<u8>,
    pub obj_hash: u64,
}

fn parse_primary(toks: &[TokKind], pos: &mut usize, exprs: &mut Vec<Expr>) -> usize {
    if *pos >= toks.len() {
        let idx = exprs.len();
        exprs.push(Expr::Num(0));
        return idx;
    }
    match toks[*pos] {
        TokKind::Num(v) => {
            *pos += 1;
            let idx = exprs.len();
            exprs.push(Expr::Num(v));
            idx
        }
        TokKind::Ident(sym) => {
            *pos += 1;
            if *pos < toks.len() && toks[*pos] == TokKind::LParen {
                *pos += 1;
                let mut args = Vec::new();
                while *pos < toks.len() && toks[*pos] != TokKind::RParen {
                    let a = parse_expr(toks, pos, exprs);
                    args.push(a);
                    if *pos < toks.len() && toks[*pos] == TokKind::Comma {
                        *pos += 1;
                    } else {
                        break;
                    }
                }
                if *pos < toks.len() && toks[*pos] == TokKind::RParen {
                    *pos += 1;
                }
                let idx = exprs.len();
                exprs.push(Expr::Call(sym, args));
                idx
            } else {
                let idx = exprs.len();
                exprs.push(Expr::Var(sym));
                idx
            }
        }
        TokKind::LParen => {
            *pos += 1;
            let inner = parse_expr(toks, pos, exprs);
            if *pos < toks.len() && toks[*pos] == TokKind::RParen {
                *pos += 1;
            }
            inner
        }
        _ => {
            *pos += 1;
            let idx = exprs.len();
            exprs.push(Expr::Num(0));
            idx
        }
    }
}

fn parse_mul(toks: &[TokKind], pos: &mut usize, exprs: &mut Vec<Expr>) -> usize {
    let mut lhs = parse_primary(toks, pos, exprs);
    while *pos < toks.len() && toks[*pos] == TokKind::Star {
        *pos += 1;
        let rhs = parse_primary(toks, pos, exprs);
        let idx = exprs.len();
        exprs.push(Expr::BinOp(2, lhs, rhs));
        lhs = idx;
    }
    lhs
}

fn parse_expr(toks: &[TokKind], pos: &mut usize, exprs: &mut Vec<Expr>) -> usize {
    let mut lhs = parse_mul(toks, pos, exprs);
    while *pos < toks.len() {
        let op = match toks[*pos] {
            TokKind::Plus => 0u8,
            TokKind::Minus => 1u8,
            _ => break,
        };
        *pos += 1;
        let rhs = parse_mul(toks, pos, exprs);
        let idx = exprs.len();
        exprs.push(Expr::BinOp(op, lhs, rhs));
        lhs = idx;
    }
    lhs
}

pub fn parse_module(toks: &[TokKind]) -> AstModule {
    let mut imports = Vec::new();
    let mut funcs = Vec::new();
    let mut pos = 0usize;

    while pos < toks.len() {
        match toks[pos] {
            TokKind::KwImport => {
                pos += 1;
                if pos < toks.len() {
                    if let TokKind::Num(mid) = toks[pos] {
                        imports.push(mid as u16);
                        pos += 1;
                    }
                }
                if pos < toks.len() && toks[pos] == TokKind::Semi {
                    pos += 1;
                }
            }
            TokKind::KwFn => {
                pos += 1;
                let fn_sym = match toks.get(pos) {
                    Some(TokKind::Ident(s)) => { pos += 1; *s }
                    _ => 0,
                };
                if toks.get(pos) == Some(&TokKind::LParen) { pos += 1; }
                let mut params = Vec::new();
                while pos < toks.len() && toks[pos] != TokKind::RParen {
                    if let TokKind::Ident(ps) = toks[pos] {
                        params.push(ps);
                        pos += 1;
                    } else {
                        pos += 1;
                    }
                    if toks.get(pos) == Some(&TokKind::Comma) {
                        pos += 1;
                    }
                }
                if toks.get(pos) == Some(&TokKind::RParen) { pos += 1; }
                if toks.get(pos) == Some(&TokKind::Arrow) {
                    pos += 1;
                    if matches!(toks.get(pos), Some(TokKind::Ident(_))) { pos += 1; }
                }
                if toks.get(pos) == Some(&TokKind::LBrace) { pos += 1; }

                let mut exprs = Vec::new();
                let mut stmts = Vec::new();
                let mut ret_expr = 0usize;

                while pos < toks.len() && toks[pos] != TokKind::RBrace {
                    if toks[pos] == TokKind::KwLet {
                        pos += 1;
                        let vsym = match toks.get(pos) {
                            Some(TokKind::Ident(s)) => { pos += 1; *s }
                            _ => 0,
                        };
                        if toks.get(pos) == Some(&TokKind::Eq) { pos += 1; }
                        let ei = parse_expr(toks, &mut pos, &mut exprs);
                        stmts.push(Stmt { var_sym: vsym, expr_idx: ei });
                        if toks.get(pos) == Some(&TokKind::Semi) { pos += 1; }
                    } else if toks[pos] == TokKind::KwReturn {
                        pos += 1;
                        ret_expr = parse_expr(toks, &mut pos, &mut exprs);
                        if toks.get(pos) == Some(&TokKind::Semi) { pos += 1; }
                    } else {
                        pos += 1;
                    }
                }
                if toks.get(pos) == Some(&TokKind::RBrace) { pos += 1; }
                if exprs.is_empty() {
                    exprs.push(Expr::Num(0));
                }
                funcs.push(FnAst { sym: fn_sym, params, exprs, stmts, ret_expr });
            }
            _ => {
                pos += 1;
            }
        }
    }

    AstModule { imports, funcs }
}

pub fn extract_signatures(ast: &AstModule) -> ModuleSignatures {
    let mut sigs = Vec::with_capacity(ast.funcs.len());
    for f in &ast.funcs {
        sigs.push(FnSig { sym: f.sym, arity: f.params.len() as u8 });
    }
    ModuleSignatures { sigs }
}

pub fn typecheck_ast(ast: &AstModule, imported_sigs: &[ModuleSignatures]) -> TypedModule {
    let mut errors = 0u32;
    let mut checked = 0u32;
    let mut buf = Vec::with_capacity(128);

    for f in &ast.funcs {
        buf.extend_from_slice(&f.sym.to_le_bytes());
        buf.push(f.params.len() as u8);
        let mut scope: Vec<u32> = f.params.clone();
        for st in &f.stmts {
            scope.push(st.var_sym);
        }
        for e in &f.exprs {
            checked += 1;
            match e {
                Expr::Num(n) => {
                    buf.push(1);
                    buf.extend_from_slice(&n.to_le_bytes());
                }
                Expr::Var(sym) => {
                    buf.push(2);
                    buf.extend_from_slice(&sym.to_le_bytes());
                    if !scope.contains(sym) {
                        errors += 1;
                    }
                }
                Expr::BinOp(op, l, r) => {
                    buf.push(3 + *op);
                    buf.extend_from_slice(&(*l as u32).to_le_bytes());
                    buf.extend_from_slice(&(*r as u32).to_le_bytes());
                }
                Expr::Call(csym, args) => {
                    buf.push(9);
                    buf.extend_from_slice(&csym.to_le_bytes());
                    buf.push(args.len() as u8);
                    let mut found = false;
                    for lf in &ast.funcs {
                        if lf.sym == *csym && lf.params.len() == args.len() {
                            found = true;
                            break;
                        }
                    }
                    if !found {
                        for im in imported_sigs {
                            for sg in &im.sigs {
                                if sg.sym == *csym && sg.arity as usize == args.len() {
                                    found = true;
                                    break;
                                }
                            }
                            if found { break; }
                        }
                    }
                    if !found {
                        errors += 1;
                    }
                }
            }
        }
    }

    let type_hash = xxh3_64(&buf);
    TypedModule { error_count: errors, type_hash, checked_ops: checked }
}

pub fn codegen_module(ast: &AstModule, typed: &TypedModule, opt_level: u8) -> CodegenObject {
    let mut code = Vec::with_capacity(256);
    code.push(opt_level);
    code.extend_from_slice(&typed.type_hash.to_le_bytes());
    code.extend_from_slice(&typed.error_count.to_le_bytes());

    for f in &ast.funcs {
        code.extend_from_slice(&f.sym.to_le_bytes());
        // Constant-fold simple expressions when opt_level >= 1
        let mut folded: Vec<Option<i32>> = Vec::with_capacity(f.exprs.len());
        for e in &f.exprs {
            match e {
                Expr::Num(n) => {
                    folded.push(Some(*n));
                    code.push(0x10);
                    code.extend_from_slice(&n.to_le_bytes());
                }
                Expr::Var(sym) => {
                    folded.push(None);
                    code.push(0x11);
                    code.extend_from_slice(&sym.to_le_bytes());
                }
                Expr::BinOp(op, l, r) => {
                    let c = if opt_level >= 1 {
                        match (folded.get(*l).copied().flatten(), folded.get(*r).copied().flatten()) {
                            (Some(a), Some(b)) => Some(match op {
                                0 => a.wrapping_add(b),
                                1 => a.wrapping_sub(b),
                                _ => a.wrapping_mul(b),
                            }),
                            _ => None,
                        }
                    } else {
                        None
                    };
                    folded.push(c);
                    if let Some(cv) = c {
                        code.push(0x10);
                        code.extend_from_slice(&cv.to_le_bytes());
                    } else {
                        code.push(0x20 + *op);
                        code.extend_from_slice(&(*l as u16).to_le_bytes());
                        code.extend_from_slice(&(*r as u16).to_le_bytes());
                    }
                }
                Expr::Call(csym, args) => {
                    folded.push(None);
                    code.push(0x30);
                    code.extend_from_slice(&csym.to_le_bytes());
                    code.push(args.len() as u8);
                }
            }
        }
        code.extend_from_slice(&(f.ret_expr as u16).to_le_bytes());
    }

    let obj_hash = xxh3_64(&code);
    CodegenObject { code_bytes: code, obj_hash }
}
