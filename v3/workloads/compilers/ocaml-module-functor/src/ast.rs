use alloc::string::String;
use alloc::vec::Vec;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModPath(pub Vec<String>);

impl ModPath {
    pub fn single(s: &str) -> Self {
        let mut v = Vec::new();
        v.push(String::from(s));
        Self(v)
    }

    pub fn head(&self) -> &str {
        self.0.first().map(|s| s.as_str()).unwrap_or("")
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TypeExpr {
    Int,
    Bool,
    Str,
    Unit,
    Var(String),
    Arrow(alloc::boxed::Box<TypeExpr>, alloc::boxed::Box<TypeExpr>),
    Tuple(Vec<TypeExpr>),
    Constr(ModPath, String, Vec<TypeExpr>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Expr {
    IntLit(i64),
    BoolLit(bool),
    UnitLit,
    Var(String),
    Path(ModPath, String),
    Lam(String, Option<TypeExpr>, alloc::boxed::Box<Expr>),
    App(alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>),
    Let(String, alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>),
    Tuple(Vec<Expr>),
    Proj(alloc::boxed::Box<Expr>, usize),
    If(alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>),
    Add(alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>),
    Eq(alloc::boxed::Box<Expr>, alloc::boxed::Box<Expr>),
    Annot(alloc::boxed::Box<Expr>, TypeExpr),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SigItem {
    TypeDecl {
        name: String,
        params: Vec<String>,
        manifest: Option<TypeExpr>,
    },
    ValDecl {
        name: String,
        ty: TypeExpr,
    },
    ModuleDecl {
        name: String,
        sig: SigExpr,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SigExpr {
    Struct(Vec<SigItem>),
    Named(String),
    Functor {
        param: String,
        arg_sig: Option<alloc::boxed::Box<SigExpr>>, // None => generative ()
        body: alloc::boxed::Box<SigExpr>,
    },
    WithType {
        base: alloc::boxed::Box<SigExpr>,
        path: Vec<String>,
        params: Vec<String>,
        ty: TypeExpr,
        destructive: bool, // `:=` vs `=`
    },
    WithModule {
        base: alloc::boxed::Box<SigExpr>,
        path: Vec<String>,
        target: ModPath,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum StructItem {
    TypeDef {
        name: String,
        params: Vec<String>,
        ty: TypeExpr,
    },
    ValDef {
        name: String,
        expr: Expr,
    },
    ModuleDef {
        name: String,
        sig_annot: Option<SigExpr>,
        module: ModExpr,
    },
    ModuleTypeDef {
        name: String,
        sig: SigExpr,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ModExpr {
    Struct(Vec<StructItem>),
    Path(ModPath),
    Functor {
        param: String,
        arg_sig: Option<SigExpr>, // None => generative ()
        body: alloc::boxed::Box<ModExpr>,
    },
    App(alloc::boxed::Box<ModExpr>, Option<alloc::boxed::Box<ModExpr>>), // None => generative ()
    Seal(alloc::boxed::Box<ModExpr>, SigExpr),
    LetMod {
        name: String,
        rhs: alloc::boxed::Box<ModExpr>,
        body: alloc::boxed::Box<ModExpr>,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum TopItem {
    ModType { name: String, sig: SigExpr },
    Mod { name: String, sig: Option<SigExpr>, expr: ModExpr },
    ValCheck { name: String, expr: Expr },
}

#[derive(Clone, Debug)]
pub struct Program {
    pub items: Vec<TopItem>,
}
