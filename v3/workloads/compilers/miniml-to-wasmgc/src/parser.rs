extern crate alloc;

use alloc::boxed::Box;
use alloc::format;
use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

use crate::ast::*;
use crate::lexer::{Token, TokenKind};

pub struct Parser {
    tokens: Vec<Token>,
    pos: usize,
}

impl Parser {
    pub fn new(tokens: Vec<Token>) -> Self {
        Self { tokens, pos: 0 }
    }

    fn peek(&self) -> &TokenKind {
        &self.tokens[self.pos].kind
    }

    fn peek_at(&self, offset: usize) -> &TokenKind {
        let idx = (self.pos + offset).min(self.tokens.len() - 1);
        &self.tokens[idx].kind
    }

    fn bump(&mut self) -> Token {
        let tok = self.tokens[self.pos].clone();
        if self.pos + 1 < self.tokens.len() {
            self.pos += 1;
        }
        tok
    }

    fn expect(&mut self, expected: &TokenKind) -> Result<(), String> {
        if self.peek() == expected {
            self.bump();
            Ok(())
        } else {
            Err(format!(
                "expected {:?}, found {:?} at {}",
                expected,
                self.peek(),
                self.tokens[self.pos].pos
            ))
        }
    }

    fn eat(&mut self, expected: &TokenKind) -> bool {
        if self.peek() == expected {
            self.bump();
            true
        } else {
            false
        }
    }

    fn parse_lower(&mut self) -> Result<String, String> {
        match self.bump() {
            Token {
                kind: TokenKind::LowerIdent(s),
                ..
            } => Ok(s),
            other => Err(format!("expected identifier, got {:?}", other)),
        }
    }

    pub fn parse_program(&mut self) -> Result<Program, String> {
        let mut type_decls = Vec::new();
        let mut bindings = Vec::new();

        while matches!(self.peek(), TokenKind::Type) {
            type_decls.push(self.parse_type_decl()?);
            self.eat(&TokenKind::SemiSemi);
        }

        // Parse top-level `let [rec] f x y = e ;;` bindings until final expression
        loop {
            if matches!(self.peek(), TokenKind::Let) && self.is_top_level_binding() {
                bindings.push(self.parse_top_binding()?);
                self.eat(&TokenKind::SemiSemi);
            } else {
                break;
            }
        }

        let main_expr = self.parse_expr()?;
        self.eat(&TokenKind::SemiSemi);
        self.expect(&TokenKind::Eof)?;

        Ok(Program {
            type_decls,
            bindings,
            main_expr,
        })
    }

    /// Look ahead to distinguish top-level `let [rec] f ... = e ;;` from local `let ... in ...`
    fn is_top_level_binding(&self) -> bool {
        let mut i = self.pos + 1;
        let mut depth = 0usize;
        let mut saw_eq = false;
        while i < self.tokens.len() {
            match self.tokens[i].kind {
                TokenKind::LParen => depth += 1,
                TokenKind::RParen => depth = depth.saturating_sub(1),
                TokenKind::Let if depth == 0 && saw_eq => {
                    // Nested let inside rhs: scan its matching `in`
                    depth += 1;
                }
                TokenKind::In if depth > 0 => {
                    depth -= 1;
                }
                TokenKind::In if depth == 0 => return false,
                TokenKind::SemiSemi if depth == 0 => return true,
                TokenKind::Eq if depth == 0 => saw_eq = true,
                TokenKind::Eof => return false,
                _ => {}
            }
            i += 1;
        }
        false
    }

    fn parse_type_decl(&mut self) -> Result<TypeDecl, String> {
        self.expect(&TokenKind::Type)?;
        let mut type_params = Vec::new();
        if let TokenKind::TypeVar(v) = self.peek().clone() {
            self.bump();
            type_params.push(v);
        } else if matches!(self.peek(), TokenKind::LParen) {
            self.bump();
            loop {
                match self.bump() {
                    Token {
                        kind: TokenKind::TypeVar(v),
                        ..
                    } => type_params.push(v),
                    other => return Err(format!("expected type param, got {:?}", other)),
                }
                if !self.eat(&TokenKind::Comma) {
                    break;
                }
            }
            self.expect(&TokenKind::RParen)?;
        }

        let name = self.parse_lower()?;
        self.expect(&TokenKind::Eq)?;
        self.eat(&TokenKind::Pipe);

        let mut ctors = Vec::new();
        loop {
            let cname = match self.bump() {
                Token {
                    kind: TokenKind::UpperIdent(s),
                    ..
                } => s,
                other => return Err(format!("expected constructor name, got {:?}", other)),
            };
            let mut fields = Vec::new();
            if self.eat(&TokenKind::Of) {
                fields.push(self.parse_type_atom()?);
                while self.eat(&TokenKind::Star) {
                    fields.push(self.parse_type_atom()?);
                }
            }
            ctors.push(CtorDecl {
                name: cname,
                fields,
            });
            if !self.eat(&TokenKind::Pipe) {
                break;
            }
        }
        Ok(TypeDecl {
            type_params,
            name,
            ctors,
        })
    }

    fn parse_type_expr(&mut self) -> Result<TypeExpr, String> {
        let mut lhs = self.parse_type_tuple()?;
        if self.eat(&TokenKind::Arrow) {
            let rhs = self.parse_type_expr()?;
            lhs = TypeExpr::Arrow(Box::new(lhs), Box::new(rhs));
        }
        Ok(lhs)
    }

    fn parse_type_tuple(&mut self) -> Result<TypeExpr, String> {
        let first = self.parse_type_atom()?;
        if !matches!(self.peek(), TokenKind::Star) {
            return Ok(first);
        }
        let mut items = vec![first];
        while self.eat(&TokenKind::Star) {
            items.push(self.parse_type_atom()?);
        }
        Ok(TypeExpr::Tuple(items))
    }

    fn parse_type_atom(&mut self) -> Result<TypeExpr, String> {
        let base = match self.peek().clone() {
            TokenKind::TypeVar(v) => {
                self.bump();
                TypeExpr::Var(v)
            }
            TokenKind::LowerIdent(name) => {
                self.bump();
                match name.as_str() {
                    "int" => TypeExpr::Int,
                    "bool" => TypeExpr::Bool,
                    _ => TypeExpr::Named(name, Vec::new()),
                }
            }
            TokenKind::LParen => {
                self.bump();
                let first = self.parse_type_expr()?;
                if self.eat(&TokenKind::Comma) {
                    // Multi-arg type application: ('a, 'b) either
                    let mut args = vec![first];
                    loop {
                        args.push(self.parse_type_expr()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                    self.expect(&TokenKind::RParen)?;
                    let tname = self.parse_lower()?;
                    return Ok(TypeExpr::Named(tname, args));
                }
                self.expect(&TokenKind::RParen)?;
                first
            }
            other => return Err(format!("unexpected token in type: {:?}", other)),
        };

        // Postfix single-argument type application: `'a list`, `int tree`, etc.
        let mut cur = base;
        while let TokenKind::LowerIdent(tname) = self.peek().clone() {
            if tname == "int" || tname == "bool" {
                break;
            }
            self.bump();
            cur = TypeExpr::Named(tname, vec![cur]);
        }
        Ok(cur)
    }

    fn parse_top_binding(&mut self) -> Result<TopBinding, String> {
        self.expect(&TokenKind::Let)?;
        let is_rec = self.eat(&TokenKind::Rec);
        let name = self.parse_lower()?;
        let mut params = Vec::new();
        while let TokenKind::LowerIdent(p) = self.peek().clone() {
            self.bump();
            params.push(p);
        }
        self.expect(&TokenKind::Eq)?;
        let body = self.parse_expr()?;
        Ok(TopBinding {
            is_rec,
            name,
            params,
            body,
        })
    }

    pub fn parse_expr(&mut self) -> Result<Expr, String> {
        match self.peek() {
            TokenKind::Let => self.parse_let(),
            TokenKind::Fun => self.parse_fun(),
            TokenKind::If => self.parse_if(),
            TokenKind::Match => self.parse_match(),
            _ => self.parse_or(),
        }
    }

    fn parse_let(&mut self) -> Result<Expr, String> {
        self.expect(&TokenKind::Let)?;
        let is_rec = self.eat(&TokenKind::Rec);
        let name = self.parse_lower()?;
        let mut params = Vec::new();
        while let TokenKind::LowerIdent(p) = self.peek().clone() {
            self.bump();
            params.push(p);
        }
        self.expect(&TokenKind::Eq)?;
        let rhs_raw = self.parse_expr()?;
        self.expect(&TokenKind::In)?;
        let body = self.parse_expr()?;

        if is_rec {
            if params.is_empty() {
                return Err(format!("let rec '{}' requires at least one parameter", name));
            }
            let first = params[0].clone();
            let mut inner = rhs_raw;
            for p in params[1..].iter().rev() {
                inner = Expr::Fun(p.clone(), Box::new(inner));
            }
            Ok(Expr::LetRec {
                name,
                param: first,
                rhs: Box::new(inner),
                body: Box::new(body),
            })
        } else {
            let mut rhs = rhs_raw;
            for p in params.into_iter().rev() {
                rhs = Expr::Fun(p, Box::new(rhs));
            }
            Ok(Expr::Let {
                name,
                rhs: Box::new(rhs),
                body: Box::new(body),
            })
        }
    }

    fn parse_fun(&mut self) -> Result<Expr, String> {
        self.expect(&TokenKind::Fun)?;
        let mut params = Vec::new();
        while let TokenKind::LowerIdent(p) = self.peek().clone() {
            self.bump();
            params.push(p);
        }
        if params.is_empty() {
            return Err(String::from("fun requires at least one parameter"));
        }
        self.expect(&TokenKind::Arrow)?;
        let mut body = self.parse_expr()?;
        for p in params.into_iter().rev() {
            body = Expr::Fun(p, Box::new(body));
        }
        Ok(body)
    }

    fn parse_if(&mut self) -> Result<Expr, String> {
        self.expect(&TokenKind::If)?;
        let cond = self.parse_expr()?;
        self.expect(&TokenKind::Then)?;
        let then_br = self.parse_expr()?;
        self.expect(&TokenKind::Else)?;
        let else_br = self.parse_expr()?;
        Ok(Expr::If {
            cond: Box::new(cond),
            then_br: Box::new(then_br),
            else_br: Box::new(else_br),
        })
    }

    fn parse_match(&mut self) -> Result<Expr, String> {
        self.expect(&TokenKind::Match)?;
        let scrutinee = self.parse_expr()?;
        self.expect(&TokenKind::With)?;
        self.eat(&TokenKind::Pipe);

        let mut arms = Vec::new();
        loop {
            let pat = self.parse_pat()?;
            self.expect(&TokenKind::Arrow)?;
            let body = self.parse_expr()?;
            arms.push(MatchArm { pat, body });
            if !self.eat(&TokenKind::Pipe) {
                break;
            }
        }
        Ok(Expr::Match {
            scrutinee: Box::new(scrutinee),
            arms,
        })
    }

    fn parse_pat(&mut self) -> Result<Pat, String> {
        self.parse_pat_ctor()
    }

    fn parse_pat_inside_parens(&mut self) -> Result<Pat, String> {
        let mut p = self.parse_pat_ctor()?;
        while self.eat(&TokenKind::Pipe) {
            let rhs = self.parse_pat_ctor()?;
            p = Pat::Or(Box::new(p), Box::new(rhs));
        }
        Ok(p)
    }

    fn parse_pat_ctor(&mut self) -> Result<Pat, String> {
        if let TokenKind::UpperIdent(cname) = self.peek().clone() {
            self.bump();
            if self.eat(&TokenKind::LParen) {
                let mut args = Vec::new();
                if !matches!(self.peek(), TokenKind::RParen) {
                    loop {
                        args.push(self.parse_pat_inside_parens()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                }
                self.expect(&TokenKind::RParen)?;
                Ok(Pat::Ctor(cname, args))
            } else if matches!(
                self.peek(),
                TokenKind::LowerIdent(_)
                    | TokenKind::Underscore
                    | TokenKind::Int(_)
                    | TokenKind::True
                    | TokenKind::False
                    | TokenKind::UpperIdent(_)
            ) {
                let arg = self.parse_pat_atom()?;
                Ok(Pat::Ctor(cname, vec![arg]))
            } else {
                Ok(Pat::Ctor(cname, Vec::new()))
            }
        } else {
            self.parse_pat_atom()
        }
    }

    fn parse_pat_atom(&mut self) -> Result<Pat, String> {
        match self.peek().clone() {
            TokenKind::Underscore => {
                self.bump();
                Ok(Pat::Wild)
            }
            TokenKind::LowerIdent(s) => {
                self.bump();
                Ok(Pat::Var(s))
            }
            TokenKind::Int(v) => {
                self.bump();
                Ok(Pat::Int(v))
            }
            TokenKind::Minus => {
                self.bump();
                match self.bump() {
                    Token {
                        kind: TokenKind::Int(v),
                        ..
                    } => Ok(Pat::Int(-v)),
                    other => Err(format!("expected int after '-' in pattern, got {:?}", other)),
                }
            }
            TokenKind::True => {
                self.bump();
                Ok(Pat::Bool(true))
            }
            TokenKind::False => {
                self.bump();
                Ok(Pat::Bool(false))
            }
            TokenKind::UpperIdent(c) => {
                self.bump();
                Ok(Pat::Ctor(c, Vec::new()))
            }
            TokenKind::LParen => {
                self.bump();
                let first = self.parse_pat_inside_parens()?;
                if self.eat(&TokenKind::Comma) {
                    let mut items = vec![first];
                    loop {
                        items.push(self.parse_pat_inside_parens()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                    self.expect(&TokenKind::RParen)?;
                    Ok(Pat::Tuple(items))
                } else {
                    self.expect(&TokenKind::RParen)?;
                    Ok(first)
                }
            }
            other => Err(format!("unexpected token in pattern: {:?}", other)),
        }
    }

    fn parse_or(&mut self) -> Result<Expr, String> {
        let mut lhs = self.parse_and()?;
        while self.eat(&TokenKind::PipePipe) {
            let rhs = self.parse_and()?;
            lhs = Expr::BinOp {
                op: BinOp::Or,
                lhs: Box::new(lhs),
                rhs: Box::new(rhs),
            };
        }
        Ok(lhs)
    }

    fn parse_and(&mut self) -> Result<Expr, String> {
        let mut lhs = self.parse_cmp()?;
        while self.eat(&TokenKind::AmpAmp) {
            let rhs = self.parse_cmp()?;
            lhs = Expr::BinOp {
                op: BinOp::And,
                lhs: Box::new(lhs),
                rhs: Box::new(rhs),
            };
        }
        Ok(lhs)
    }

    fn parse_cmp(&mut self) -> Result<Expr, String> {
        let mut lhs = self.parse_add()?;
        loop {
            let op = match self.peek() {
                TokenKind::Eq => BinOp::Eq,
                TokenKind::Ne => BinOp::Ne,
                TokenKind::Lt => BinOp::Lt,
                TokenKind::Le => BinOp::Le,
                TokenKind::Gt => BinOp::Gt,
                TokenKind::Ge => BinOp::Ge,
                _ => break,
            };
            self.bump();
            let rhs = self.parse_add()?;
            lhs = Expr::BinOp {
                op,
                lhs: Box::new(lhs),
                rhs: Box::new(rhs),
            };
        }
        Ok(lhs)
    }

    fn parse_add(&mut self) -> Result<Expr, String> {
        let mut lhs = self.parse_mul()?;
        loop {
            let op = match self.peek() {
                TokenKind::Plus => BinOp::Add,
                TokenKind::Minus => BinOp::Sub,
                _ => break,
            };
            self.bump();
            let rhs = self.parse_mul()?;
            lhs = Expr::BinOp {
                op,
                lhs: Box::new(lhs),
                rhs: Box::new(rhs),
            };
        }
        Ok(lhs)
    }

    fn parse_mul(&mut self) -> Result<Expr, String> {
        let mut lhs = self.parse_unary()?;
        loop {
            let op = match self.peek() {
                TokenKind::Star => BinOp::Mul,
                TokenKind::Slash => BinOp::Div,
                TokenKind::Percent => BinOp::Mod,
                _ => break,
            };
            self.bump();
            let rhs = self.parse_unary()?;
            lhs = Expr::BinOp {
                op,
                lhs: Box::new(lhs),
                rhs: Box::new(rhs),
            };
        }
        Ok(lhs)
    }

    fn parse_unary(&mut self) -> Result<Expr, String> {
        if self.eat(&TokenKind::Minus) {
            let arg = self.parse_unary()?;
            return Ok(Expr::UnOp {
                op: UnOp::Neg,
                arg: Box::new(arg),
            });
        }
        if self.eat(&TokenKind::Not) {
            let arg = self.parse_unary()?;
            return Ok(Expr::UnOp {
                op: UnOp::Not,
                arg: Box::new(arg),
            });
        }
        self.parse_app()
    }

    fn is_atom_start(&self) -> bool {
        matches!(
            self.peek(),
            TokenKind::Int(_)
                | TokenKind::True
                | TokenKind::False
                | TokenKind::LowerIdent(_)
                | TokenKind::UpperIdent(_)
                | TokenKind::LParen
        )
    }

    fn parse_app(&mut self) -> Result<Expr, String> {
        // Constructor application: `Ctor(a, b)` or `Ctor x` or nullary `Ctor`
        if let TokenKind::UpperIdent(cname) = self.peek().clone() {
            self.bump();
            if matches!(self.peek(), TokenKind::LParen) {
                self.bump();
                let mut args = Vec::new();
                if !matches!(self.peek(), TokenKind::RParen) {
                    loop {
                        args.push(self.parse_expr()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                }
                self.expect(&TokenKind::RParen)?;
                return Ok(Expr::Ctor(cname, args));
            } else if self.is_atom_start() && !matches!(self.peek_at(0), TokenKind::UpperIdent(_))
            {
                let arg = self.parse_atom()?;
                return Ok(Expr::Ctor(cname, vec![arg]));
            } else {
                return Ok(Expr::Ctor(cname, Vec::new()));
            }
        }

        let mut func = self.parse_atom()?;
        while self.is_atom_start() {
            let arg = self.parse_atom()?;
            func = Expr::App(Box::new(func), Box::new(arg));
        }
        Ok(func)
    }

    fn parse_atom(&mut self) -> Result<Expr, String> {
        match self.peek().clone() {
            TokenKind::Int(v) => {
                self.bump();
                Ok(Expr::Int(v))
            }
            TokenKind::True => {
                self.bump();
                Ok(Expr::Bool(true))
            }
            TokenKind::False => {
                self.bump();
                Ok(Expr::Bool(false))
            }
            TokenKind::LowerIdent(s) => {
                self.bump();
                Ok(Expr::Var(s))
            }
            TokenKind::UpperIdent(c) => {
                self.bump();
                if matches!(self.peek(), TokenKind::LParen) {
                    self.bump();
                    let mut args = Vec::new();
                    if !matches!(self.peek(), TokenKind::RParen) {
                        loop {
                            args.push(self.parse_expr()?);
                            if !self.eat(&TokenKind::Comma) {
                                break;
                            }
                        }
                    }
                    self.expect(&TokenKind::RParen)?;
                    Ok(Expr::Ctor(c, args))
                } else {
                    Ok(Expr::Ctor(c, Vec::new()))
                }
            }
            TokenKind::LParen => {
                self.bump();
                let first = self.parse_expr()?;
                if self.eat(&TokenKind::Comma) {
                    let mut items = vec![first];
                    loop {
                        items.push(self.parse_expr()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                    self.expect(&TokenKind::RParen)?;
                    Ok(Expr::Tuple(items))
                } else {
                    self.expect(&TokenKind::RParen)?;
                    Ok(first)
                }
            }
            other => Err(format!(
                "unexpected token {:?} at {}",
                other, self.tokens[self.pos].pos
            )),
        }
    }
}
