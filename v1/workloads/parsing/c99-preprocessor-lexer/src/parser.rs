use bitflags::bitflags;
use xxhash_rust::xxh3::Xxh3;
use crate::intern::{Interner, SymId, SYM_NONE};
use crate::lexer::{TokKind, Token};
use crate::symtab::{SymKind, SymTab};

bitflags! {
    #[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
    pub struct DeclSpecs: u32 {
        const TYPEDEF  = 1 << 0;
        const STATIC   = 1 << 1;
        const EXTERN   = 1 << 2;
        const INLINE   = 1 << 3;
        const AUTO     = 1 << 4;
        const REGISTER = 1 << 5;
        const CONST    = 1 << 6;
        const VOLATILE = 1 << 7;
        const RESTRICT = 1 << 8;
        const VOID     = 1 << 9;
        const CHAR     = 1 << 10;
        const SHORT    = 1 << 11;
        const INT      = 1 << 12;
        const LONG     = 1 << 13;
        const FLOAT    = 1 << 14;
        const DOUBLE   = 1 << 15;
        const SIGNED   = 1 << 16;
        const UNSIGNED = 1 << 17;
        const BOOL     = 1 << 18;
        const STRUCT   = 1 << 19;
        const UNION    = 1 << 20;
        const ENUM     = 1 << 21;
        const USER_TY  = 1 << 22;
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum NodeKind {
    Empty = 0,
    TranslationUnit,
    VarDecl,
    TypedefDecl,
    FuncDef,
    ParamDecl,
    StructDef,
    UnionDef,
    EnumDef,
    FieldDecl,
    StaticAssert,
    // Statements
    BlockStmt,
    IfStmt,
    WhileStmt,
    DoWhileStmt,
    ForStmt,
    SwitchStmt,
    CaseStmt,
    DefaultStmt,
    ReturnStmt,
    BreakStmt,
    ContinueStmt,
    GotoStmt,
    LabelStmt,
    ExprStmt,
    // Expressions
    IntExpr,
    FloatExpr,
    CharExpr,
    StrExpr,
    IdentExpr,
    UnaryExpr,
    BinaryExpr,
    AssignExpr,
    TernaryExpr,
    CallExpr,
    IndexExpr,
    MemberExpr,
    DerefMemberExpr,
    PostfixExpr,
    CastExpr,
    SizeofTypeExpr,
    SizeofExpr,
    InitListExpr,
    DesignatedInitExpr,
    CompoundLitExpr,
}

#[derive(Clone, Copy)]
pub struct AstNode {
    pub kind: NodeKind,
    pub op: u8,
    pub ptr_depth: u8,
    pub flags: u32,
    pub sym: SymId,
    pub val: i64,
    pub a: u32,
    pub b: u32,
    pub c: u32,
    pub d: u32,
    pub child_start: u32,
    pub child_len: u16,
}

impl AstNode {
    pub const EMPTY: AstNode = AstNode {
        kind: NodeKind::Empty,
        op: 0,
        ptr_depth: 0,
        flags: 0,
        sym: SYM_NONE,
        val: 0,
        a: NONE,
        b: NONE,
        c: NONE,
        d: NONE,
        child_start: 0,
        child_len: 0,
    };
}

pub const NONE: u32 = 0;
const NODE_CAP: usize = 8192;
const CHILD_CAP: usize = 16384;

pub struct AstPool {
    pub nodes: [AstNode; NODE_CAP],
    pub node_len: usize,
    pub children: [u32; CHILD_CAP],
    pub child_len: usize,
}

impl AstPool {
    pub const fn new_uninit() -> Self {
        Self {
            nodes: [AstNode::EMPTY; NODE_CAP],
            node_len: 0,
            children: [NONE; CHILD_CAP],
            child_len: 0,
        }
    }

    pub fn reset(&mut self) {
        self.node_len = 1; // Reserve node 0 as NONE
        self.nodes[0] = AstNode::EMPTY;
        self.child_len = 0;
    }

    pub fn push_node(&mut self, node: AstNode) -> u32 {
        if self.node_len >= NODE_CAP {
            return NONE;
        }
        let id = self.node_len as u32;
        self.nodes[self.node_len] = node;
        self.node_len += 1;
        id
    }

    pub fn push_children(&mut self, items: &[u32]) -> (u32, u16) {
        let start = self.child_len as u32;
        let mut count = 0u16;
        for &it in items {
            if self.child_len >= CHILD_CAP {
                break;
            }
            self.children[self.child_len] = it;
            self.child_len += 1;
            count += 1;
        }
        (start, count)
    }

    pub fn hash_tree(&self, root: u32, interner: &Interner, hasher: &mut Xxh3) {
        if root == NONE || (root as usize) >= self.node_len {
            hasher.update(&[0xFF]);
            return;
        }
        let n = self.nodes[root as usize];
        let mut hdr = [0u8; 24];
        hdr[0] = n.kind as u8;
        hdr[1] = n.op;
        hdr[2] = n.ptr_depth;
        hdr[3] = (n.child_len & 0xFF) as u8;
        hdr[4..8].copy_from_slice(&n.flags.to_le_bytes());
        hdr[8..16].copy_from_slice(&n.val.to_le_bytes());
        let sh = if n.sym != SYM_NONE { interner.hash_of(n.sym) } else { 0 };
        hdr[16..24].copy_from_slice(&sh.to_le_bytes());
        hasher.update(&hdr);

        if n.a != NONE { self.hash_tree(n.a, interner, hasher); }
        if n.b != NONE { self.hash_tree(n.b, interner, hasher); }
        if n.c != NONE { self.hash_tree(n.c, interner, hasher); }
        if n.d != NONE { self.hash_tree(n.d, interner, hasher); }

        let s = n.child_start as usize;
        let e = (s + n.child_len as usize).min(self.child_len);
        let mut i = s;
        while i < e {
            self.hash_tree(self.children[i], interner, hasher);
            i += 1;
        }
    }
}

pub struct ParseStats {
    pub func_defs: u32,
    pub var_decls: u32,
    pub typedef_decls: u32,
    pub struct_defs: u32,
    pub casts: u32,
    pub errors: u32,
}

impl ParseStats {
    pub const ZERO: ParseStats = ParseStats {
        func_defs: 0,
        var_decls: 0,
        typedef_decls: 0,
        struct_defs: 0,
        casts: 0,
        errors: 0,
    };
}

pub struct Parser<'a> {
    toks: &'a [Token],
    pos: usize,
    pub symtab: &'a mut SymTab,
    pub ast: &'a mut AstPool,
    pub stats: ParseStats,
}

impl<'a> Parser<'a> {
    pub fn new(toks: &'a [Token], symtab: &'a mut SymTab, ast: &'a mut AstPool) -> Self {
        Self {
            toks,
            pos: 0,
            symtab,
            ast,
            stats: ParseStats::ZERO,
        }
    }

    #[inline]
    fn peek(&self) -> Token {
        self.toks.get(self.pos).copied().unwrap_or(Token::EOF)
    }

    #[inline]
    fn peek_kind(&self) -> TokKind {
        self.peek().kind
    }

    #[inline]
    fn peek_at(&self, delta: usize) -> Token {
        self.toks.get(self.pos + delta).copied().unwrap_or(Token::EOF)
    }

    #[inline]
    fn bump(&mut self) -> Token {
        let t = self.peek();
        if self.pos < self.toks.len() && t.kind != TokKind::Eof {
            self.pos += 1;
        }
        t
    }

    #[inline]
    fn eat(&mut self, kind: TokKind) -> bool {
        if self.peek_kind() == kind {
            self.bump();
            true
        } else {
            false
        }
    }

    fn expect(&mut self, kind: TokKind) {
        if !self.eat(kind) {
            self.stats.errors += 1;
        }
    }

    /// True if current token starts a declaration specifier (consulting the scoped typedef table!)
    fn starts_decl(&self) -> bool {
        match self.peek_kind() {
            TokKind::KwTypedef
            | TokKind::KwStatic
            | TokKind::KwExtern
            | TokKind::KwInline
            | TokKind::KwAuto
            | TokKind::KwRegister
            | TokKind::KwConst
            | TokKind::KwVolatile
            | TokKind::KwRestrict
            | TokKind::KwVoid
            | TokKind::KwChar
            | TokKind::KwShort
            | TokKind::KwInt
            | TokKind::KwLong
            | TokKind::KwFloat
            | TokKind::KwDouble
            | TokKind::KwSigned
            | TokKind::KwUnsigned
            | TokKind::KwBool
            | TokKind::KwStruct
            | TokKind::KwUnion
            | TokKind::KwEnum
            | TokKind::KwStaticAssert => true,
            TokKind::Ident => self.symtab.is_typedef(self.peek().sym),
            _ => false,
        }
    }

    fn starts_type_name(&self) -> bool {
        match self.peek_kind() {
            TokKind::KwConst
            | TokKind::KwVolatile
            | TokKind::KwRestrict
            | TokKind::KwVoid
            | TokKind::KwChar
            | TokKind::KwShort
            | TokKind::KwInt
            | TokKind::KwLong
            | TokKind::KwFloat
            | TokKind::KwDouble
            | TokKind::KwSigned
            | TokKind::KwUnsigned
            | TokKind::KwBool
            | TokKind::KwStruct
            | TokKind::KwUnion
            | TokKind::KwEnum => true,
            TokKind::Ident => self.symtab.is_typedef(self.peek().sym),
            _ => false,
        }
    }

    pub fn parse_translation_unit(&mut self) -> u32 {
        let mut items = [NONE; 256];
        let mut count = 0usize;
        let mut guard = 0usize;

        while self.peek_kind() != TokKind::Eof && guard < 4096 {
            guard += 1;
            let before = self.pos;
            if self.eat(TokKind::Semi) {
                continue;
            }
            let node = if self.peek_kind() == TokKind::KwStaticAssert {
                self.parse_static_assert()
            } else {
                self.parse_external_decl()
            };
            if node != NONE && count < items.len() {
                items[count] = node;
                count += 1;
            }
            if self.pos == before {
                self.stats.errors += 1;
                self.bump();
            }
        }

        let (cs, cl) = self.ast.push_children(&items[..count]);
        let mut tu = AstNode::EMPTY;
        tu.kind = NodeKind::TranslationUnit;
        tu.child_start = cs;
        tu.child_len = cl;
        self.ast.push_node(tu)
    }

    fn parse_static_assert(&mut self) -> u32 {
        self.expect(TokKind::KwStaticAssert);
        self.expect(TokKind::LParen);
        let cond = self.parse_assign_expr();
        let mut msg = SYM_NONE;
        if self.eat(TokKind::Comma) && self.peek_kind() == TokKind::StrLit {
            msg = self.bump().sym;
        }
        self.expect(TokKind::RParen);
        self.expect(TokKind::Semi);
        let mut n = AstNode::EMPTY;
        n.kind = NodeKind::StaticAssert;
        n.sym = msg;
        n.a = cond;
        self.ast.push_node(n)
    }

    fn parse_decl_specs(&mut self) -> (DeclSpecs, SymId, u32) {
        let mut specs = DeclSpecs::empty();
        let mut type_sym = SYM_NONE;
        let mut tag_node = NONE;
        let mut has_base_type = false;

        loop {
            match self.peek_kind() {
                TokKind::KwTypedef => { self.bump(); specs |= DeclSpecs::TYPEDEF; }
                TokKind::KwStatic => { self.bump(); specs |= DeclSpecs::STATIC; }
                TokKind::KwExtern => { self.bump(); specs |= DeclSpecs::EXTERN; }
                TokKind::KwInline => { self.bump(); specs |= DeclSpecs::INLINE; }
                TokKind::KwAuto => { self.bump(); specs |= DeclSpecs::AUTO; }
                TokKind::KwRegister => { self.bump(); specs |= DeclSpecs::REGISTER; }
                TokKind::KwConst => { self.bump(); specs |= DeclSpecs::CONST; }
                TokKind::KwVolatile => { self.bump(); specs |= DeclSpecs::VOLATILE; }
                TokKind::KwRestrict => { self.bump(); specs |= DeclSpecs::RESTRICT; }
                TokKind::KwVoid => { self.bump(); specs |= DeclSpecs::VOID; has_base_type = true; }
                TokKind::KwChar => { self.bump(); specs |= DeclSpecs::CHAR; has_base_type = true; }
                TokKind::KwShort => { self.bump(); specs |= DeclSpecs::SHORT; has_base_type = true; }
                TokKind::KwInt => { self.bump(); specs |= DeclSpecs::INT; has_base_type = true; }
                TokKind::KwLong => { self.bump(); specs |= DeclSpecs::LONG; has_base_type = true; }
                TokKind::KwFloat => { self.bump(); specs |= DeclSpecs::FLOAT; has_base_type = true; }
                TokKind::KwDouble => { self.bump(); specs |= DeclSpecs::DOUBLE; has_base_type = true; }
                TokKind::KwSigned => { self.bump(); specs |= DeclSpecs::SIGNED; has_base_type = true; }
                TokKind::KwUnsigned => { self.bump(); specs |= DeclSpecs::UNSIGNED; has_base_type = true; }
                TokKind::KwBool => { self.bump(); specs |= DeclSpecs::BOOL; has_base_type = true; }
                TokKind::KwStruct | TokKind::KwUnion => {
                    let is_union = self.bump().kind == TokKind::KwUnion;
                    specs |= if is_union { DeclSpecs::UNION } else { DeclSpecs::STRUCT };
                    has_base_type = true;
                    let (tn, tsym) = self.parse_struct_or_union(is_union);
                    tag_node = tn;
                    type_sym = tsym;
                }
                TokKind::KwEnum => {
                    self.bump();
                    specs |= DeclSpecs::ENUM;
                    has_base_type = true;
                    let (tn, tsym) = self.parse_enum();
                    tag_node = tn;
                    type_sym = tsym;
                }
                TokKind::Ident if !has_base_type && self.symtab.is_typedef(self.peek().sym) => {
                    type_sym = self.bump().sym;
                    specs |= DeclSpecs::USER_TY;
                    has_base_type = true;
                }
                _ => break,
            }
        }
        (specs, type_sym, tag_node)
    }

    fn parse_struct_or_union(&mut self, is_union: bool) -> (u32, SymId) {
        let mut tag = SYM_NONE;
        if self.peek_kind() == TokKind::Ident {
            tag = self.bump().sym;
            self.symtab.insert(tag, SymKind::Tag, 0);
        }
        if !self.eat(TokKind::LBrace) {
            return (NONE, tag);
        }
        self.stats.struct_defs += 1;
        let mut fields = [NONE; 64];
        let mut fcnt = 0usize;
        while self.peek_kind() != TokKind::RBrace && self.peek_kind() != TokKind::Eof {
            let before = self.pos;
            if self.eat(TokKind::Semi) {
                continue;
            }
            let (fspecs, ftsym, ftag) = self.parse_decl_specs();
            let _ = ftsym;
            loop {
                let (fname, fptr, is_fn, _) = self.parse_declarator(false);
                let _ = is_fn;
                // Optional bitfield width `: expr`
                let mut bw = NONE;
                if self.eat(TokKind::Colon) {
                    bw = self.parse_ternary_expr();
                }
                let mut fn_node = AstNode::EMPTY;
                fn_node.kind = NodeKind::FieldDecl;
                fn_node.sym = fname;
                fn_node.ptr_depth = fptr;
                fn_node.flags = fspecs.bits();
                fn_node.a = ftag;
                fn_node.b = bw;
                let id = self.ast.push_node(fn_node);
                if fcnt < fields.len() {
                    fields[fcnt] = id;
                    fcnt += 1;
                }
                if !self.eat(TokKind::Comma) {
                    break;
                }
            }
            self.expect(TokKind::Semi);
            if self.pos == before {
                self.bump();
            }
        }
        self.expect(TokKind::RBrace);
        let (cs, cl) = self.ast.push_children(&fields[..fcnt]);
        let mut n = AstNode::EMPTY;
        n.kind = if is_union { NodeKind::UnionDef } else { NodeKind::StructDef };
        n.sym = tag;
        n.child_start = cs;
        n.child_len = cl;
        (self.ast.push_node(n), tag)
    }

    fn parse_enum(&mut self) -> (u32, SymId) {
        let mut tag = SYM_NONE;
        if self.peek_kind() == TokKind::Ident {
            tag = self.bump().sym;
            self.symtab.insert(tag, SymKind::Tag, 0);
        }
        if !self.eat(TokKind::LBrace) {
            return (NONE, tag);
        }
        let mut items = [NONE; 64];
        let mut icnt = 0usize;
        let mut next_val: i64 = 0;
        while self.peek_kind() != TokKind::RBrace && self.peek_kind() != TokKind::Eof {
            if self.peek_kind() != TokKind::Ident {
                self.bump();
                break;
            }
            let ename = self.bump().sym;
            let mut val_expr = NONE;
            if self.eat(TokKind::Eq) {
                val_expr = self.parse_assign_expr();
                if val_expr != NONE && self.ast.nodes[val_expr as usize].kind == NodeKind::IntExpr {
                    next_val = self.ast.nodes[val_expr as usize].val;
                }
            }
            self.symtab.insert(ename, SymKind::EnumConst, 0);
            let mut en = AstNode::EMPTY;
            en.kind = NodeKind::IntExpr;
            en.sym = ename;
            en.val = next_val;
            en.a = val_expr;
            next_val += 1;
            let id = self.ast.push_node(en);
            if icnt < items.len() {
                items[icnt] = id;
                icnt += 1;
            }
            if !self.eat(TokKind::Comma) {
                break;
            }
        }
        self.expect(TokKind::RBrace);
        let (cs, cl) = self.ast.push_children(&items[..icnt]);
        let mut n = AstNode::EMPTY;
        n.kind = NodeKind::EnumDef;
        n.sym = tag;
        n.child_start = cs;
        n.child_len = cl;
        (self.ast.push_node(n), tag)
    }

    /// Parses a C99 declarator (pointers, parenthesized/function-pointer declarators,
    /// array suffixes, and parameter lists).
    /// Returns (declared_sym, pointer_depth, is_function_declarator, param_nodes_range)
    fn parse_declarator(&mut self, record_params: bool) -> (SymId, u8, bool, (u32, u16)) {
        let mut ptr_depth = 0u8;
        while self.eat(TokKind::Star) {
            ptr_depth = ptr_depth.saturating_add(1);
            while matches!(
                self.peek_kind(),
                TokKind::KwConst | TokKind::KwVolatile | TokKind::KwRestrict
            ) {
                self.bump();
            }
        }

        let mut name = SYM_NONE;
        if self.eat(TokKind::LParen) {
            // Grouped / function-pointer declarator e.g. `(*fn_ptr)(int, int)`
            let (inner_name, inner_ptr, _, _) = self.parse_declarator(false);
            name = inner_name;
            ptr_depth = ptr_depth.saturating_add(inner_ptr);
            self.expect(TokKind::RParen);
        } else if self.peek_kind() == TokKind::Ident {
            name = self.bump().sym;
        }

        let mut is_func = false;
        let mut param_range = (0u32, 0u16);

        loop {
            if self.eat(TokKind::LBracket) {
                while matches!(
                    self.peek_kind(),
                    TokKind::KwConst | TokKind::KwVolatile | TokKind::KwRestrict | TokKind::KwStatic
                ) {
                    self.bump();
                }
                if self.peek_kind() != TokKind::RBracket {
                    let _ = self.parse_assign_expr();
                }
                self.expect(TokKind::RBracket);
            } else if self.eat(TokKind::LParen) {
                is_func = true;
                param_range = self.parse_param_list(record_params);
                self.expect(TokKind::RParen);
            } else {
                break;
            }
        }

        (name, ptr_depth, is_func, param_range)
    }

    fn parse_param_list(&mut self, record_params: bool) -> (u32, u16) {
        let mut params = [NONE; 16];
        let mut pcnt = 0usize;
        if self.peek_kind() == TokKind::RParen {
            return (0, 0);
        }
        // Handle `(void)` cleanly
        if self.peek_kind() == TokKind::KwVoid && self.peek_at(1).kind == TokKind::RParen {
            self.bump();
            return (0, 0);
        }
        loop {
            if self.eat(TokKind::Ellipsis) {
                break;
            }
            let before = self.pos;
            let (pspecs, _ptsym, ptag) = self.parse_decl_specs();
            let (pname, pptr, _, _) = self.parse_declarator(false);
            if record_params && pname != SYM_NONE {
                self.symtab.insert(pname, SymKind::Var, pspecs.bits());
            }
            let mut pn = AstNode::EMPTY;
            pn.kind = NodeKind::ParamDecl;
            pn.sym = pname;
            pn.ptr_depth = pptr;
            pn.flags = pspecs.bits();
            pn.a = ptag;
            let id = self.ast.push_node(pn);
            if pcnt < params.len() {
                params[pcnt] = id;
                pcnt += 1;
            }
            if !self.eat(TokKind::Comma) {
                break;
            }
            if self.pos == before {
                break;
            }
        }
        self.ast.push_children(&params[..pcnt])
    }

    fn parse_external_decl(&mut self) -> u32 {
        let (specs, _tsym, tag_node) = self.parse_decl_specs();
        if self.eat(TokKind::Semi) {
            return tag_node;
        }

        let is_typedef = specs.contains(DeclSpecs::TYPEDEF);

        // Save position so we can open function scope cleanly if it's a function definition
        let (name, ptr_depth, is_func, (pstart, plen)) = self.parse_declarator(false);

        // Function definition: declarator followed by `{`
        if is_func && self.peek_kind() == TokKind::LBrace {
            self.symtab.insert(name, SymKind::Func, specs.bits());
            self.symtab.push_scope();
            // Register parameters into function scope from AST param nodes
            let s = pstart as usize;
            let e = (s + plen as usize).min(self.ast.child_len);
            let mut i = s;
            while i < e {
                let pid = self.ast.children[i];
                if pid != NONE {
                    let pn = self.ast.nodes[pid as usize];
                    if pn.sym != SYM_NONE {
                        self.symtab.insert(pn.sym, SymKind::Var, pn.flags);
                    }
                }
                i += 1;
            }
            let body = self.parse_compound_stmt_inner();
            self.symtab.pop_scope();
            self.stats.func_defs += 1;

            let mut fnode = AstNode::EMPTY;
            fnode.kind = NodeKind::FuncDef;
            fnode.sym = name;
            fnode.ptr_depth = ptr_depth;
            fnode.flags = specs.bits();
            fnode.a = tag_node;
            fnode.b = body;
            fnode.child_start = pstart;
            fnode.child_len = plen;
            return self.ast.push_node(fnode);
        }

        // Otherwise, variable / typedef / function prototype declaration list
        let mut decls = [NONE; 16];
        let mut dcnt = 0usize;

        let mut cur_name = name;
        let mut cur_ptr = ptr_depth;
        loop {
            let mut init = NONE;
            if self.eat(TokKind::Eq) {
                init = self.parse_initializer();
            }
            if is_typedef {
                self.symtab.insert(cur_name, SymKind::Typedef, specs.bits());
                self.stats.typedef_decls += 1;
            } else {
                self.symtab.insert(cur_name, SymKind::Var, specs.bits());
                self.stats.var_decls += 1;
            }
            let mut dn = AstNode::EMPTY;
            dn.kind = if is_typedef { NodeKind::TypedefDecl } else { NodeKind::VarDecl };
            dn.sym = cur_name;
            dn.ptr_depth = cur_ptr;
            dn.flags = specs.bits();
            dn.a = tag_node;
            dn.b = init;
            let id = self.ast.push_node(dn);
            if dcnt < decls.len() {
                decls[dcnt] = id;
                dcnt += 1;
            }
            if !self.eat(TokKind::Comma) {
                break;
            }
            let (n2, p2, _, _) = self.parse_declarator(false);
            cur_name = n2;
            cur_ptr = p2;
        }
        self.expect(TokKind::Semi);

        if dcnt == 1 {
            decls[0]
        } else {
            let (cs, cl) = self.ast.push_children(&decls[..dcnt]);
            let mut grp = AstNode::EMPTY;
            grp.kind = NodeKind::BlockStmt;
            grp.child_start = cs;
            grp.child_len = cl;
            self.ast.push_node(grp)
        }
    }

    fn parse_initializer(&mut self) -> u32 {
        if self.eat(TokKind::LBrace) {
            let mut items = [NONE; 64];
            let mut cnt = 0usize;
            while self.peek_kind() != TokKind::RBrace && self.peek_kind() != TokKind::Eof {
                let before = self.pos;
                // C99 designated initializer: `.field = val` or `[idx] = val`
                let item = if self.peek_kind() == TokKind::Dot || self.peek_kind() == TokKind::LBracket {
                    let mut field_sym = SYM_NONE;
                    let mut idx_expr = NONE;
                    while self.peek_kind() == TokKind::Dot || self.peek_kind() == TokKind::LBracket {
                        if self.eat(TokKind::Dot) {
                            if self.peek_kind() == TokKind::Ident {
                                field_sym = self.bump().sym;
                            }
                        } else if self.eat(TokKind::LBracket) {
                            idx_expr = self.parse_ternary_expr();
                            self.expect(TokKind::RBracket);
                        }
                    }
                    let _ = self.eat(TokKind::Eq);
                    let val = self.parse_initializer();
                    let mut dn = AstNode::EMPTY;
                    dn.kind = NodeKind::DesignatedInitExpr;
                    dn.sym = field_sym;
                    dn.a = idx_expr;
                    dn.b = val;
                    self.ast.push_node(dn)
                } else {
                    self.parse_initializer()
                };
                if cnt < items.len() {
                    items[cnt] = item;
                    cnt += 1;
                }
                if !self.eat(TokKind::Comma) {
                    break;
                }
                if self.pos == before {
                    self.bump();
                }
            }
            self.expect(TokKind::RBrace);
            let (cs, cl) = self.ast.push_children(&items[..cnt]);
            let mut ln = AstNode::EMPTY;
            ln.kind = NodeKind::InitListExpr;
            ln.child_start = cs;
            ln.child_len = cl;
            self.ast.push_node(ln)
        } else {
            self.parse_assign_expr()
        }
    }

    fn parse_compound_stmt(&mut self) -> u32 {
        self.symtab.push_scope();
        let node = self.parse_compound_stmt_inner();
        self.symtab.pop_scope();
        node
    }

    fn parse_compound_stmt_inner(&mut self) -> u32 {
        self.expect(TokKind::LBrace);
        let mut stmts = [NONE; 128];
        let mut cnt = 0usize;
        while self.peek_kind() != TokKind::RBrace && self.peek_kind() != TokKind::Eof {
            let before = self.pos;
            let s = if self.peek_kind() == TokKind::KwStaticAssert {
                self.parse_static_assert()
            } else if self.starts_decl() {
                self.parse_external_decl()
            } else {
                self.parse_stmt()
            };
            if s != NONE && cnt < stmts.len() {
                stmts[cnt] = s;
                cnt += 1;
            }
            if self.pos == before {
                self.stats.errors += 1;
                self.bump();
            }
        }
        self.expect(TokKind::RBrace);
        let (cs, cl) = self.ast.push_children(&stmts[..cnt]);
        let mut bn = AstNode::EMPTY;
        bn.kind = NodeKind::BlockStmt;
        bn.child_start = cs;
        bn.child_len = cl;
        self.ast.push_node(bn)
    }

    fn parse_stmt(&mut self) -> u32 {
        match self.peek_kind() {
            TokKind::LBrace => self.parse_compound_stmt(),
            TokKind::Semi => {
                self.bump();
                NONE
            }
            TokKind::KwIf => {
                self.bump();
                self.expect(TokKind::LParen);
                let cond = self.parse_expr();
                self.expect(TokKind::RParen);
                let then_s = self.parse_stmt();
                let else_s = if self.eat(TokKind::KwElse) { self.parse_stmt() } else { NONE };
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::IfStmt;
                n.a = cond;
                n.b = then_s;
                n.c = else_s;
                self.ast.push_node(n)
            }
            TokKind::KwWhile => {
                self.bump();
                self.expect(TokKind::LParen);
                let cond = self.parse_expr();
                self.expect(TokKind::RParen);
                let body = self.parse_stmt();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::WhileStmt;
                n.a = cond;
                n.b = body;
                self.ast.push_node(n)
            }
            TokKind::KwDo => {
                self.bump();
                let body = self.parse_stmt();
                self.expect(TokKind::KwWhile);
                self.expect(TokKind::LParen);
                let cond = self.parse_expr();
                self.expect(TokKind::RParen);
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::DoWhileStmt;
                n.a = body;
                n.b = cond;
                self.ast.push_node(n)
            }
            TokKind::KwFor => {
                self.bump();
                self.expect(TokKind::LParen);
                self.symtab.push_scope();
                let init = if self.eat(TokKind::Semi) {
                    NONE
                } else if self.starts_decl() {
                    self.parse_external_decl()
                } else {
                    let e = self.parse_expr();
                    self.expect(TokKind::Semi);
                    e
                };
                let cond = if self.peek_kind() != TokKind::Semi {
                    self.parse_expr()
                } else {
                    NONE
                };
                self.expect(TokKind::Semi);
                let step = if self.peek_kind() != TokKind::RParen {
                    self.parse_expr()
                } else {
                    NONE
                };
                self.expect(TokKind::RParen);
                let body = self.parse_stmt();
                self.symtab.pop_scope();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::ForStmt;
                n.a = init;
                n.b = cond;
                n.c = step;
                n.d = body;
                self.ast.push_node(n)
            }
            TokKind::KwSwitch => {
                self.bump();
                self.expect(TokKind::LParen);
                let expr = self.parse_expr();
                self.expect(TokKind::RParen);
                let body = self.parse_stmt();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::SwitchStmt;
                n.a = expr;
                n.b = body;
                self.ast.push_node(n)
            }
            TokKind::KwCase => {
                self.bump();
                let val = self.parse_ternary_expr();
                self.expect(TokKind::Colon);
                let inner = self.parse_stmt();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::CaseStmt;
                n.a = val;
                n.b = inner;
                self.ast.push_node(n)
            }
            TokKind::KwDefault => {
                self.bump();
                self.expect(TokKind::Colon);
                let inner = self.parse_stmt();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::DefaultStmt;
                n.a = inner;
                self.ast.push_node(n)
            }
            TokKind::KwReturn => {
                self.bump();
                let expr = if self.peek_kind() != TokKind::Semi {
                    self.parse_expr()
                } else {
                    NONE
                };
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::ReturnStmt;
                n.a = expr;
                self.ast.push_node(n)
            }
            TokKind::KwBreak => {
                self.bump();
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::BreakStmt;
                self.ast.push_node(n)
            }
            TokKind::KwContinue => {
                self.bump();
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::ContinueStmt;
                self.ast.push_node(n)
            }
            TokKind::KwGoto => {
                self.bump();
                let lbl = if self.peek_kind() == TokKind::Ident {
                    self.bump().sym
                } else {
                    SYM_NONE
                };
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::GotoStmt;
                n.sym = lbl;
                self.ast.push_node(n)
            }
            TokKind::Ident if self.peek_at(1).kind == TokKind::Colon => {
                let lbl = self.bump().sym;
                self.bump(); // ':'
                let inner = self.parse_stmt();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::LabelStmt;
                n.sym = lbl;
                n.a = inner;
                self.ast.push_node(n)
            }
            _ => {
                let expr = self.parse_expr();
                self.expect(TokKind::Semi);
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::ExprStmt;
                n.a = expr;
                self.ast.push_node(n)
            }
        }
    }

    // -------------------------------------------------------------------------
    // C99 Expression Parser (Comma -> Assignment -> Ternary -> Pratt Binary -> Cast -> Unary -> Postfix)
    // -------------------------------------------------------------------------

    fn parse_expr(&mut self) -> u32 {
        let mut lhs = self.parse_assign_expr();
        while self.eat(TokKind::Comma) {
            let rhs = self.parse_assign_expr();
            let mut n = AstNode::EMPTY;
            n.kind = NodeKind::BinaryExpr;
            n.op = TokKind::Comma as u8;
            n.a = lhs;
            n.b = rhs;
            lhs = self.ast.push_node(n);
        }
        lhs
    }

    fn parse_assign_expr(&mut self) -> u32 {
        let lhs = self.parse_ternary_expr();
        if matches!(
            self.peek_kind(),
            TokKind::Eq
                | TokKind::StarEq
                | TokKind::SlashEq
                | TokKind::PercentEq
                | TokKind::PlusEq
                | TokKind::MinusEq
                | TokKind::ShlEq
                | TokKind::ShrEq
                | TokKind::AmpEq
                | TokKind::CaretEq
                | TokKind::PipeEq
        ) {
            let op = self.bump().kind as u8;
            let rhs = self.parse_assign_expr(); // right-associative
            let mut n = AstNode::EMPTY;
            n.kind = NodeKind::AssignExpr;
            n.op = op;
            n.a = lhs;
            n.b = rhs;
            self.ast.push_node(n)
        } else {
            lhs
        }
    }

    fn parse_ternary_expr(&mut self) -> u32 {
        let cond = self.parse_binary_expr(1);
        if self.eat(TokKind::Question) {
            let then_e = self.parse_expr();
            self.expect(TokKind::Colon);
            let else_e = self.parse_ternary_expr();
            let mut n = AstNode::EMPTY;
            n.kind = NodeKind::TernaryExpr;
            n.a = cond;
            n.b = then_e;
            n.c = else_e;
            self.ast.push_node(n)
        } else {
            cond
        }
    }

    fn bin_prec(k: TokKind) -> u8 {
        match k {
            TokKind::OrOr => 1,
            TokKind::AndAnd => 2,
            TokKind::Pipe => 3,
            TokKind::Caret => 4,
            TokKind::Amp => 5,
            TokKind::EqEq | TokKind::NotEq => 6,
            TokKind::Lt | TokKind::Le | TokKind::Gt | TokKind::Ge => 7,
            TokKind::Shl | TokKind::Shr => 8,
            TokKind::Plus | TokKind::Minus => 9,
            TokKind::Star | TokKind::Slash | TokKind::Percent => 10,
            _ => 0,
        }
    }

    fn parse_binary_expr(&mut self, min_prec: u8) -> u32 {
        let mut lhs = self.parse_cast_expr();
        loop {
            let prec = Self::bin_prec(self.peek_kind());
            if prec < min_prec {
                break;
            }
            let op = self.bump().kind as u8;
            let rhs = self.parse_binary_expr(prec + 1);
            let mut n = AstNode::EMPTY;
            n.kind = NodeKind::BinaryExpr;
            n.op = op;
            n.a = lhs;
            n.b = rhs;
            lhs = self.ast.push_node(n);
        }
        lhs
    }

    fn parse_cast_expr(&mut self) -> u32 {
        // Disambiguate `(type-name) expr` and C99 compound literal `(type-name){ init }`
        // vs parenthesized expression `(expr)` using the scoped typedef symbol table!
        if self.peek_kind() == TokKind::LParen {
            let saved = self.pos;
            self.bump(); // '('
            if self.starts_type_name() {
                let (specs, tsym, tag_node) = self.parse_decl_specs();
                let (_, ptr_depth, _, _) = self.parse_declarator(false);
                if self.eat(TokKind::RParen) {
                    if self.peek_kind() == TokKind::LBrace {
                        // C99 compound literal: `(type){ ... }`
                        let init = self.parse_initializer();
                        let mut n = AstNode::EMPTY;
                        n.kind = NodeKind::CompoundLitExpr;
                        n.sym = tsym;
                        n.ptr_depth = ptr_depth;
                        n.flags = specs.bits();
                        n.a = tag_node;
                        n.b = init;
                        return self.ast.push_node(n);
                    }
                    let inner = self.parse_cast_expr();
                    self.stats.casts += 1;
                    let mut n = AstNode::EMPTY;
                    n.kind = NodeKind::CastExpr;
                    n.sym = tsym;
                    n.ptr_depth = ptr_depth;
                    n.flags = specs.bits();
                    n.a = tag_node;
                    n.b = inner;
                    return self.ast.push_node(n);
                }
            }
            self.pos = saved;
        }
        self.parse_unary_expr()
    }

    fn parse_unary_expr(&mut self) -> u32 {
        match self.peek_kind() {
            TokKind::PlusPlus
            | TokKind::MinusMinus
            | TokKind::Plus
            | TokKind::Minus
            | TokKind::Bang
            | TokKind::Tilde
            | TokKind::Star
            | TokKind::Amp => {
                let op = self.bump().kind as u8;
                let operand = self.parse_cast_expr();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::UnaryExpr;
                n.op = op;
                n.a = operand;
                self.ast.push_node(n)
            }
            TokKind::KwSizeof => {
                self.bump();
                if self.peek_kind() == TokKind::LParen {
                    let saved = self.pos;
                    self.bump();
                    if self.starts_type_name() {
                        let (specs, tsym, tag_node) = self.parse_decl_specs();
                        let (_, ptr_depth, _, _) = self.parse_declarator(false);
                        if self.eat(TokKind::RParen) {
                            let mut n = AstNode::EMPTY;
                            n.kind = NodeKind::SizeofTypeExpr;
                            n.sym = tsym;
                            n.ptr_depth = ptr_depth;
                            n.flags = specs.bits();
                            n.a = tag_node;
                            return self.ast.push_node(n);
                        }
                    }
                    self.pos = saved;
                }
                let operand = self.parse_unary_expr();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::SizeofExpr;
                n.a = operand;
                self.ast.push_node(n)
            }
            _ => self.parse_postfix_expr(),
        }
    }

    fn parse_postfix_expr(&mut self) -> u32 {
        let mut lhs = self.parse_primary_expr();
        loop {
            match self.peek_kind() {
                TokKind::LBracket => {
                    self.bump();
                    let idx = self.parse_expr();
                    self.expect(TokKind::RBracket);
                    let mut n = AstNode::EMPTY;
                    n.kind = NodeKind::IndexExpr;
                    n.a = lhs;
                    n.b = idx;
                    lhs = self.ast.push_node(n);
                }
                TokKind::LParen => {
                    self.bump();
                    let mut args = [NONE; 16];
                    let mut acnt = 0usize;
                    if self.peek_kind() != TokKind::RParen {
                        loop {
                            let arg = self.parse_assign_expr();
                            if acnt < args.len() {
                                args[acnt] = arg;
                                acnt += 1;
                            }
                            if !self.eat(TokKind::Comma) {
                                break;
                            }
                        }
                    }
                    self.expect(TokKind::RParen);
                    let (cs, cl) = self.ast.push_children(&args[..acnt]);
                    let mut n = AstNode::EMPTY;
                    n.kind = NodeKind::CallExpr;
                    n.a = lhs;
                    n.child_start = cs;
                    n.child_len = cl;
                    lhs = self.ast.push_node(n);
                }
                TokKind::Dot | TokKind::Arrow => {
                    let is_arrow = self.bump().kind == TokKind::Arrow;
                    let field = if self.peek_kind() == TokKind::Ident {
                        self.bump().sym
                    } else {
                        SYM_NONE
                    };
                    let mut n = AstNode::EMPTY;
                    n.kind = if is_arrow { NodeKind::DerefMemberExpr } else { NodeKind::MemberExpr };
                    n.sym = field;
                    n.a = lhs;
                    lhs = self.ast.push_node(n);
                }
                TokKind::PlusPlus | TokKind::MinusMinus => {
                    let op = self.bump().kind as u8;
                    let mut n = AstNode::EMPTY;
                    n.kind = NodeKind::PostfixExpr;
                    n.op = op;
                    n.a = lhs;
                    lhs = self.ast.push_node(n);
                }
                _ => break,
            }
        }
        lhs
    }

    fn parse_primary_expr(&mut self) -> u32 {
        let t = self.peek();
        match t.kind {
            TokKind::IntLit => {
                self.bump();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::IntExpr;
                n.sym = t.sym;
                n.val = t.int_val;
                self.ast.push_node(n)
            }
            TokKind::FloatLit => {
                self.bump();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::FloatExpr;
                n.sym = t.sym;
                self.ast.push_node(n)
            }
            TokKind::CharLit => {
                self.bump();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::CharExpr;
                n.val = t.int_val;
                self.ast.push_node(n)
            }
            TokKind::StrLit => {
                self.bump();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::StrExpr;
                n.sym = t.sym;
                n.val = t.int_val;
                self.ast.push_node(n)
            }
            TokKind::Ident => {
                self.bump();
                let mut n = AstNode::EMPTY;
                n.kind = NodeKind::IdentExpr;
                n.sym = t.sym;
                self.ast.push_node(n)
            }
            TokKind::LParen => {
                self.bump();
                let inner = self.parse_expr();
                self.expect(TokKind::RParen);
                inner
            }
            _ => {
                self.stats.errors += 1;
                self.bump();
                NONE
            }
        }
    }
}
