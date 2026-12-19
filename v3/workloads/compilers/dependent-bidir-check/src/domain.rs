use crate::syntax::{Lvl, Term};

#[derive(Clone, Copy, Debug)]
pub enum Env<'a> {
    Nil,
    Cons(&'a Val<'a>, &'a Env<'a>),
}

impl<'a> Env<'a> {
    pub fn lookup(&self, ix: u32) -> &'a Val<'a> {
        let mut cur = self;
        let mut k = ix;
        loop {
            match cur {
                Env::Cons(v, rest) => {
                    if k == 0 {
                        return v;
                    }
                    k -= 1;
                    cur = rest;
                }
                Env::Nil => panic!("unbound index"),
            }
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Closure<'a> {
    pub env: &'a Env<'a>,
    pub body: &'a Term<'a>,
}

#[derive(Clone, Copy, Debug)]
pub enum Elim<'a> {
    App(&'a Val<'a>),
    Fst,
    Snd,
    NatElim(&'a Val<'a>, &'a Val<'a>, &'a Val<'a>),
    VecElim(&'a Val<'a>, &'a Val<'a>, &'a Val<'a>, &'a Val<'a>, &'a Val<'a>),
    JElim(&'a Val<'a>, &'a Val<'a>, &'a Val<'a>, &'a Val<'a>, &'a Val<'a>),
}

#[derive(Clone, Copy, Debug)]
pub enum Spine<'a> {
    Nil,
    Snoc(&'a Spine<'a>, Elim<'a>),
}

#[derive(Clone, Copy, Debug)]
pub enum Val<'a> {
    VUniv(u32),
    VPi(&'a Val<'a>, Closure<'a>),
    VLam(Closure<'a>),
    VSigma(&'a Val<'a>, Closure<'a>),
    VPair(&'a Val<'a>, &'a Val<'a>),
    VNat,
    VZero,
    VSucc(&'a Val<'a>),
    VVec(&'a Val<'a>, &'a Val<'a>),
    VVNil(&'a Val<'a>),
    VVCons(&'a Val<'a>, &'a Val<'a>, &'a Val<'a>, &'a Val<'a>),
    VEq(&'a Val<'a>, &'a Val<'a>, &'a Val<'a>),
    VRefl(&'a Val<'a>, &'a Val<'a>),
    VNeutral(Lvl, &'a Spine<'a>),
}
