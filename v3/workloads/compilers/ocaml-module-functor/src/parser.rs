use alloc::boxed::Box;
use alloc::string::String;
use alloc::vec::Vec;

use crate::ast::*;
use crate::lexer::Tok;

pub struct Parser<'a> {
    toks: &'a [Tok],
    pos: usize,
}

impl<'a> Parser<'a> {
    pub fn new(toks: &'a [Tok]) -> Self {
        Self { toks, pos: 0 }
    }

    fn peek(&self) -> &Tok {
        self.toks.get(self.pos).unwrap_or(&Tok::Eof)
    }

    fn peek2(&self) -> &Tok {
        self.toks.get(self.pos + 1).unwrap_or(&Tok::Eof)
    }

    fn bump(&mut self) -> Tok {
        let t = self.peek().clone();
        if self.pos < self.toks.len() {
            self.pos += 1;
        }
        t
    }

    fn eat(&mut self, expected: &Tok) -> bool {
        if self.peek() == expected {
            self.bump();
            true
        } else {
            false
        }
    }

    fn expect_ident(&mut self) -> Result<String, &'static str> {
        match self.bump() {
            Tok::Ident(s) => Ok(s),
            _ => Err("expected lowercase identifier"),
        }
    }

    fn expect_upper(&mut self) -> Result<String, &'static str> {
        match self.bump() {
            Tok::Upper(s) => Ok(s),
            _ => Err("expected uppercase module identifier"),
        }
    }

    pub fn parse_program(&mut self) -> Result<Program, &'static str> {
        let mut items = Vec::new();
        while *self.peek() != Tok::Eof {
            while self.eat(&Tok::Semi) {}
            if *self.peek() == Tok::Eof {
                break;
            }
            if self.eat(&Tok::Module) {
                if self.eat(&Tok::Type) {
                    let name = self.expect_upper()?;
                    if !self.eat(&Tok::Eq) {
                        return Err("expected '=' in module type");
                    }
                    let sig = self.parse_sig_expr()?;
                    items.push(TopItem::ModType { name, sig });
                } else {
                    let name = self.expect_upper()?;
                    let mut params: Vec<(String, Option<SigExpr>)> = Vec::new();
                    while *self.peek() == Tok::LParen {
                        self.bump();
                        if self.eat(&Tok::RParen) {
                            params.push((String::from("_unit"), None));
                        } else {
                            let pname = self.expect_upper()?;
                            if !self.eat(&Tok::Colon) {
                                return Err("expected ':' in functor param");
                            }
                            let psig = self.parse_sig_expr()?;
                            if !self.eat(&Tok::RParen) {
                                return Err("expected ')' in functor param");
                            }
                            params.push((pname, Some(psig)));
                        }
                    }
                    let sig = if self.eat(&Tok::Colon) {
                        Some(self.parse_sig_expr()?)
                    } else {
                        None
                    };
                    if !self.eat(&Tok::Eq) {
                        return Err("expected '=' in module binding");
                    }
                    let mut rhs = self.parse_mod_expr()?;
                    if let Some(s) = sig.clone() {
                        if params.is_empty() {
                            rhs = ModExpr::Seal(Box::new(rhs), s);
                        } else {
                            rhs = ModExpr::Seal(Box::new(rhs), s);
                        }
                    }
                    for (pname, psig) in params.into_iter().rev() {
                        rhs = ModExpr::Functor {
                            param: pname,
                            arg_sig: psig,
                            body: Box::new(rhs),
                        };
                    }
                    items.push(TopItem::Mod { name, sig: None, expr: rhs });
                }
            } else if self.eat(&Tok::Let) {
                let name = self.expect_ident()?;
                if !self.eat(&Tok::Eq) {
                    return Err("expected '=' in top let");
                }
                let expr = self.parse_expr()?;
                items.push(TopItem::ValCheck { name, expr });
            } else {
                return Err("unexpected top-level token");
            }
        }
        Ok(Program { items })
    }

    fn parse_mod_path(&mut self) -> Result<ModPath, &'static str> {
        let mut parts = Vec::new();
        parts.push(self.expect_upper()?);
        while *self.peek() == Tok::Dot {
            if matches!(self.peek2(), Tok::Upper(_)) {
                self.bump();
                parts.push(self.expect_upper()?);
            } else {
                break;
            }
        }
        Ok(ModPath(parts))
    }

    fn parse_type_params(&mut self) -> Result<Vec<String>, &'static str> {
        let mut params = Vec::new();
        if *self.peek() == Tok::Tick {
            self.bump();
            params.push(self.expect_ident()?);
        } else if *self.peek() == Tok::LParen && *self.peek2() == Tok::Tick {
            self.bump();
            loop {
                if !self.eat(&Tok::Tick) {
                    return Err("expected type param");
                }
                params.push(self.expect_ident()?);
                if !self.eat(&Tok::Comma) {
                    break;
                }
            }
            if !self.eat(&Tok::RParen) {
                return Err("expected ')' after type params");
            }
        }
        Ok(params)
    }

    fn parse_type_expr(&mut self) -> Result<TypeExpr, &'static str> {
        let lhs = self.parse_type_tuple()?;
        if self.eat(&Tok::Arrow) {
            let rhs = self.parse_type_expr()?;
            Ok(TypeExpr::Arrow(Box::new(lhs), Box::new(rhs)))
        } else {
            Ok(lhs)
        }
    }

    fn parse_type_tuple(&mut self) -> Result<TypeExpr, &'static str> {
        let first = self.parse_type_app()?;
        if *self.peek() != Tok::Star {
            return Ok(first);
        }
        let mut elems = Vec::new();
        elems.push(first);
        while self.eat(&Tok::Star) {
            elems.push(self.parse_type_app()?);
        }
        Ok(TypeExpr::Tuple(elems))
    }

    fn parse_type_app(&mut self) -> Result<TypeExpr, &'static str> {
        let mut args: Vec<TypeExpr> = Vec::new();
        if *self.peek() == Tok::LParen {
            // Could be grouped type or tuple of type args `(a, b) t`
            self.bump();
            let first = self.parse_type_expr()?;
            if self.eat(&Tok::Comma) {
                args.push(first);
                loop {
                    args.push(self.parse_type_expr()?);
                    if !self.eat(&Tok::Comma) {
                        break;
                    }
                }
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')' in type args");
                }
                let base = self.parse_type_constr_only(args)?;
                return Ok(base);
            }
            if !self.eat(&Tok::RParen) {
                return Err("expected ')' in grouped type");
            }
            let mut cur = first;
            while matches!(self.peek(), Tok::Ident(_) | Tok::Upper(_)) {
                cur = self.parse_type_constr_only(alloc::vec![cur])?;
            }
            return Ok(cur);
        }

        let mut cur = self.parse_type_atom()?;
        while matches!(self.peek(), Tok::Ident(_) | Tok::Upper(_)) {
            cur = self.parse_type_constr_only(alloc::vec![cur])?;
        }
        Ok(cur)
    }

    fn parse_type_constr_only(&mut self, args: Vec<TypeExpr>) -> Result<TypeExpr, &'static str> {
        if matches!(self.peek(), Tok::Upper(_)) {
            let mp = self.parse_mod_path()?;
            if !self.eat(&Tok::Dot) {
                return Err("expected '.' after module path in type");
            }
            let name = self.expect_ident()?;
            Ok(TypeExpr::Constr(mp, name, args))
        } else {
            let name = self.expect_ident()?;
            Ok(TypeExpr::Constr(ModPath(Vec::new()), name, args))
        }
    }

    fn parse_type_atom(&mut self) -> Result<TypeExpr, &'static str> {
        match self.bump() {
            Tok::IntKw => Ok(TypeExpr::Int),
            Tok::BoolKw => Ok(TypeExpr::Bool),
            Tok::StrKw => Ok(TypeExpr::Str),
            Tok::UnitKw => Ok(TypeExpr::Unit),
            Tok::Tick => Ok(TypeExpr::Var(self.expect_ident()?)),
            Tok::Ident(name) => Ok(TypeExpr::Constr(ModPath(Vec::new()), name, Vec::new())),
            Tok::Upper(first) => {
                let mut parts = alloc::vec![first];
                while *self.peek() == Tok::Dot && matches!(self.peek2(), Tok::Upper(_)) {
                    self.bump();
                    parts.push(self.expect_upper()?);
                }
                if !self.eat(&Tok::Dot) {
                    return Err("expected '.t' after module path in type");
                }
                let tname = self.expect_ident()?;
                Ok(TypeExpr::Constr(ModPath(parts), tname, Vec::new()))
            }
            _ => Err("expected type atom"),
        }
    }

    pub fn parse_sig_expr(&mut self) -> Result<SigExpr, &'static str> {
        let mut base = if self.eat(&Tok::Functor) {
            if !self.eat(&Tok::LParen) {
                return Err("expected '(' in functor sig");
            }
            let (param, arg_sig) = if self.eat(&Tok::RParen) {
                (String::from("_unit"), None)
            } else {
                let p = self.expect_upper()?;
                if !self.eat(&Tok::Colon) {
                    return Err("expected ':' in functor sig param");
                }
                let s = self.parse_sig_expr()?;
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')' in functor sig param");
                }
                (p, Some(Box::new(s)))
            };
            if !self.eat(&Tok::Arrow) {
                return Err("expected '->' in functor sig");
            }
            let body = self.parse_sig_expr()?;
            SigExpr::Functor {
                param,
                arg_sig,
                body: Box::new(body),
            }
        } else if self.eat(&Tok::Sig) {
            let mut items = Vec::new();
            while *self.peek() != Tok::End && *self.peek() != Tok::Eof {
                if self.eat(&Tok::Type) {
                    let params = self.parse_type_params()?;
                    let name = self.expect_ident()?;
                    let manifest = if self.eat(&Tok::Eq) {
                        Some(self.parse_type_expr()?)
                    } else {
                        None
                    };
                    items.push(SigItem::TypeDecl { name, params, manifest });
                } else if self.eat(&Tok::Val) {
                    let name = self.expect_ident()?;
                    if !self.eat(&Tok::Colon) {
                        return Err("expected ':' in val decl");
                    }
                    let ty = self.parse_type_expr()?;
                    items.push(SigItem::ValDecl { name, ty });
                } else if self.eat(&Tok::Module) {
                    let name = self.expect_upper()?;
                    if !self.eat(&Tok::Colon) {
                        return Err("expected ':' in module decl");
                    }
                    let sig = self.parse_sig_expr()?;
                    items.push(SigItem::ModuleDecl { name, sig });
                } else {
                    return Err("unexpected token in sig ... end");
                }
            }
            if !self.eat(&Tok::End) {
                return Err("expected 'end' closing sig");
            }
            SigExpr::Struct(items)
        } else if self.eat(&Tok::LParen) {
            let inner = self.parse_sig_expr()?;
            if !self.eat(&Tok::RParen) {
                return Err("expected ')'");
            }
            inner
        } else {
            let name = self.expect_upper()?;
            SigExpr::Named(name)
        };

        while self.eat(&Tok::With) {
            if self.eat(&Tok::Type) {
                let params = self.parse_type_params()?;
                let mut path = Vec::new();
                while matches!(self.peek(), Tok::Upper(_)) {
                    path.push(self.expect_upper()?);
                    if !self.eat(&Tok::Dot) {
                        return Err("expected '.' in with type path");
                    }
                }
                path.push(self.expect_ident()?);
                let destructive = if self.eat(&Tok::ColonEq) {
                    true
                } else if self.eat(&Tok::Eq) {
                    false
                } else {
                    return Err("expected '=' or ':=' in with type");
                };
                let ty = self.parse_type_expr()?;
                base = SigExpr::WithType {
                    base: Box::new(base),
                    path,
                    params,
                    ty,
                    destructive,
                };
            } else if self.eat(&Tok::Module) {
                let mut path = Vec::new();
                path.push(self.expect_upper()?);
                while self.eat(&Tok::Dot) {
                    path.push(self.expect_upper()?);
                }
                if !self.eat(&Tok::Eq) {
                    return Err("expected '=' in with module");
                }
                let target = self.parse_mod_path()?;
                base = SigExpr::WithModule {
                    base: Box::new(base),
                    path,
                    target,
                };
            } else {
                return Err("expected 'type' or 'module' after 'with'");
            }
            // Allow `and type ...`? Keep `with ...` chaining
        }
        Ok(base)
    }

    pub fn parse_mod_expr(&mut self) -> Result<ModExpr, &'static str> {
        if self.eat(&Tok::Functor) {
            if !self.eat(&Tok::LParen) {
                return Err("expected '(' in functor");
            }
            let (param, arg_sig) = if self.eat(&Tok::RParen) {
                (String::from("_unit"), None)
            } else {
                let p = self.expect_upper()?;
                if !self.eat(&Tok::Colon) {
                    return Err("expected ':' in functor");
                }
                let s = self.parse_sig_expr()?;
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')' in functor");
                }
                (p, Some(s))
            };
            if !self.eat(&Tok::Arrow) {
                return Err("expected '->' in functor");
            }
            let body = self.parse_mod_expr()?;
            return Ok(ModExpr::Functor {
                param,
                arg_sig,
                body: Box::new(body),
            });
        }

        if self.eat(&Tok::Let) {
            if !self.eat(&Tok::Module) {
                return Err("expected 'module' after 'let' in module expr");
            }
            let name = self.expect_upper()?;
            if !self.eat(&Tok::Eq) {
                return Err("expected '='");
            }
            let rhs = self.parse_mod_expr()?;
            if !self.eat(&Tok::In) {
                return Err("expected 'in'");
            }
            let body = self.parse_mod_expr()?;
            return Ok(ModExpr::LetMod {
                name,
                rhs: Box::new(rhs),
                body: Box::new(body),
            });
        }

        let mut base = self.parse_mod_atom()?;
        while *self.peek() == Tok::LParen {
            self.bump();
            if self.eat(&Tok::RParen) {
                base = ModExpr::App(Box::new(base), None);
            } else {
                let arg = self.parse_mod_expr()?;
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')' in functor application");
                }
                base = ModExpr::App(Box::new(base), Some(Box::new(arg)));
            }
        }
        Ok(base)
    }

    fn parse_mod_atom(&mut self) -> Result<ModExpr, &'static str> {
        if self.eat(&Tok::Struct) {
            let mut items = Vec::new();
            while *self.peek() != Tok::End && *self.peek() != Tok::Eof {
                if self.eat(&Tok::Type) {
                    let params = self.parse_type_params()?;
                    let name = self.expect_ident()?;
                    if !self.eat(&Tok::Eq) {
                        return Err("expected '=' in struct type");
                    }
                    let ty = self.parse_type_expr()?;
                    items.push(StructItem::TypeDef { name, params, ty });
                } else if self.eat(&Tok::Let) {
                    let name = self.expect_ident()?;
                    let mut lam_params: Vec<(String, Option<TypeExpr>)> = Vec::new();
                    while *self.peek() != Tok::Eq && *self.peek() != Tok::Colon && *self.peek() != Tok::Eof {
                        if self.eat(&Tok::LParen) {
                            let pn = self.expect_ident()?;
                            let pt = if self.eat(&Tok::Colon) {
                                Some(self.parse_type_expr()?)
                            } else {
                                None
                            };
                            if !self.eat(&Tok::RParen) {
                                return Err("expected ')'");
                            }
                            lam_params.push((pn, pt));
                        } else {
                            let pn = self.expect_ident()?;
                            lam_params.push((pn, None));
                        }
                    }
                    let ret_ty = if self.eat(&Tok::Colon) {
                        Some(self.parse_type_expr()?)
                    } else {
                        None
                    };
                    if !self.eat(&Tok::Eq) {
                        return Err("expected '=' in let binding");
                    }
                    let mut expr = self.parse_expr()?;
                    if let Some(rt) = ret_ty {
                        expr = Expr::Annot(Box::new(expr), rt);
                    }
                    for (pn, pt) in lam_params.into_iter().rev() {
                        expr = Expr::Lam(pn, pt, Box::new(expr));
                    }
                    items.push(StructItem::ValDef { name, expr });
                } else if self.eat(&Tok::Module) {
                    if self.eat(&Tok::Type) {
                        let name = self.expect_upper()?;
                        if !self.eat(&Tok::Eq) {
                            return Err("expected '='");
                        }
                        let sig = self.parse_sig_expr()?;
                        items.push(StructItem::ModuleTypeDef { name, sig });
                    } else {
                        let name = self.expect_upper()?;
                        let sig_annot = if self.eat(&Tok::Colon) {
                            Some(self.parse_sig_expr()?)
                        } else {
                            None
                        };
                        if !self.eat(&Tok::Eq) {
                            return Err("expected '=' in submodule");
                        }
                        let module = self.parse_mod_expr()?;
                        items.push(StructItem::ModuleDef { name, sig_annot, module });
                    }
                } else {
                    return Err("unexpected token in struct ... end");
                }
            }
            if !self.eat(&Tok::End) {
                return Err("expected 'end'");
            }
            Ok(ModExpr::Struct(items))
        } else if self.eat(&Tok::LParen) {
            let m = self.parse_mod_expr()?;
            if self.eat(&Tok::Colon) {
                let s = self.parse_sig_expr()?;
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')' closing sealed module");
                }
                Ok(ModExpr::Seal(Box::new(m), s))
            } else {
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')'");
                }
                Ok(m)
            }
        } else {
            Ok(ModExpr::Path(self.parse_mod_path()?))
        }
    }

    fn parse_expr(&mut self) -> Result<Expr, &'static str> {
        if self.eat(&Tok::Fun) {
            let mut params = Vec::new();
            while *self.peek() != Tok::Arrow && *self.peek() != Tok::Eof {
                if self.eat(&Tok::LParen) {
                    let pn = self.expect_ident()?;
                    let pt = if self.eat(&Tok::Colon) {
                        Some(self.parse_type_expr()?)
                    } else {
                        None
                    };
                    if !self.eat(&Tok::RParen) {
                        return Err("expected ')'");
                    }
                    params.push((pn, pt));
                } else {
                    params.push((self.expect_ident()?, None));
                }
            }
            if !self.eat(&Tok::Arrow) {
                return Err("expected '->' in fun");
            }
            let mut body = self.parse_expr()?;
            for (pn, pt) in params.into_iter().rev() {
                body = Expr::Lam(pn, pt, Box::new(body));
            }
            return Ok(body);
        }
        if self.eat(&Tok::Let) {
            let name = self.expect_ident()?;
            if !self.eat(&Tok::Eq) {
                return Err("expected '=' in let");
            }
            let rhs = self.parse_expr()?;
            if !self.eat(&Tok::In) {
                return Err("expected 'in'");
            }
            let body = self.parse_expr()?;
            return Ok(Expr::Let(name, Box::new(rhs), Box::new(body)));
        }
        if self.eat(&Tok::If) {
            let c = self.parse_expr()?;
            if !self.eat(&Tok::Then) {
                return Err("expected 'then'");
            }
            let t = self.parse_expr()?;
            if !self.eat(&Tok::Else) {
                return Err("expected 'else'");
            }
            let e = self.parse_expr()?;
            return Ok(Expr::If(Box::new(c), Box::new(t), Box::new(e)));
        }
        self.parse_cmp()
    }

    fn parse_cmp(&mut self) -> Result<Expr, &'static str> {
        let mut lhs = self.parse_add()?;
        while self.eat(&Tok::Eq) {
            let rhs = self.parse_add()?;
            lhs = Expr::Eq(Box::new(lhs), Box::new(rhs));
        }
        Ok(lhs)
    }

    fn parse_add(&mut self) -> Result<Expr, &'static str> {
        let mut lhs = self.parse_app()?;
        while self.eat(&Tok::Plus) {
            let rhs = self.parse_app()?;
            lhs = Expr::Add(Box::new(lhs), Box::new(rhs));
        }
        Ok(lhs)
    }

    fn parse_app(&mut self) -> Result<Expr, &'static str> {
        let mut fn_expr = self.parse_expr_atom()?;
        loop {
            match self.peek() {
                Tok::IntLit(_) | Tok::True | Tok::False | Tok::Ident(_) | Tok::Upper(_) | Tok::LParen => {
                    let arg = self.parse_expr_atom()?;
                    fn_expr = Expr::App(Box::new(fn_expr), Box::new(arg));
                }
                _ => break,
            }
        }
        Ok(fn_expr)
    }

    fn parse_expr_atom(&mut self) -> Result<Expr, &'static str> {
        match self.bump() {
            Tok::IntLit(v) => Ok(Expr::IntLit(v)),
            Tok::True => Ok(Expr::BoolLit(true)),
            Tok::False => Ok(Expr::BoolLit(false)),
            Tok::Ident(s) => Ok(Expr::Var(s)),
            Tok::Upper(first) => {
                let mut parts = alloc::vec![first];
                while *self.peek() == Tok::Dot && matches!(self.peek2(), Tok::Upper(_)) {
                    self.bump();
                    parts.push(self.expect_upper()?);
                }
                if !self.eat(&Tok::Dot) {
                    return Err("expected '.val' after module path");
                }
                let v = self.expect_ident()?;
                Ok(Expr::Path(ModPath(parts), v))
            }
            Tok::LParen => {
                if self.eat(&Tok::RParen) {
                    return Ok(Expr::UnitLit);
                }
                let first = self.parse_expr()?;
                if self.eat(&Tok::Comma) {
                    let mut tup = alloc::vec![first];
                    loop {
                        tup.push(self.parse_expr()?);
                        if !self.eat(&Tok::Comma) {
                            break;
                        }
                    }
                    if !self.eat(&Tok::RParen) {
                        return Err("expected ')' in tuple");
                    }
                    return Ok(Expr::Tuple(tup));
                }
                if self.eat(&Tok::Colon) {
                    let ty = self.parse_type_expr()?;
                    if !self.eat(&Tok::RParen) {
                        return Err("expected ')' in annotated expr");
                    }
                    return Ok(Expr::Annot(Box::new(first), ty));
                }
                if !self.eat(&Tok::RParen) {
                    return Err("expected ')'");
                }
                Ok(first)
            }
            _ => Err("expected expression atom"),
        }
    }
}
