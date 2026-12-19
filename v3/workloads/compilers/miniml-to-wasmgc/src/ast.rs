extern crate alloc;

use alloc::boxed::Box;
use alloc::string::String;
use alloc::vec::Vec;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Program {
    pub type_decls: Vec<TypeDecl>,
    pub bindings: Vec<TopBinding>,
    pub main_expr: Expr,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TypeDecl {
    pub type_params: Vec<String>,
    pub name: String,
    pub ctors: Vec<CtorDecl>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CtorDecl {
    pub name: String,
    pub fields: Vec<TypeExpr>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TypeExpr {
    Int,
    Bool,
    Var(String),
    Arrow(Box<TypeExpr>, Box<TypeExpr>),
    Tuple(Vec<TypeExpr>),
    Named(String, Vec<TypeExpr>),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TopBinding {
    pub is_rec: bool,
    pub name: String,
    pub params: Vec<String>,
    pub body: Expr,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum BinOp {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Eq,
    Ne,
    Lt,
    Le,
    Gt,
    Ge,
    And,
    Or,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum UnOp {
    Neg,
    Not,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pat {
    Wild,
    Var(String),
    Int(i32),
    Bool(bool),
    Tuple(Vec<Pat>),
    Ctor(String, Vec<Pat>),
    Or(Box<Pat>, Box<Pat>),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MatchArm {
    pub pat: Pat,
    pub body: Expr,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Expr {
    Int(i32),
    Bool(bool),
    Var(String),
    Fun(String, Box<Expr>),
    App(Box<Expr>, Box<Expr>),
    Let {
        name: String,
        rhs: Box<Expr>,
        body: Box<Expr>,
    },
    LetRec {
        name: String,
        param: String,
        rhs: Box<Expr>,
        body: Box<Expr>,
    },
    If {
        cond: Box<Expr>,
        then_br: Box<Expr>,
        else_br: Box<Expr>,
    },
    BinOp {
        op: BinOp,
        lhs: Box<Expr>,
        rhs: Box<Expr>,
    },
    UnOp {
        op: UnOp,
        arg: Box<Expr>,
    },
    Tuple(Vec<Expr>),
    Ctor(String, Vec<Expr>),
    Match {
        scrutinee: Box<Expr>,
        arms: Vec<MatchArm>,
    },
}
