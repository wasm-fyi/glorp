#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Name(pub u32);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Ix(pub u32);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Lvl(pub u32);

#[derive(Clone, Copy, Debug)]
pub enum Raw<'a> {
    Var(Name),
    Univ(u32),
    Pi(Name, &'a Raw<'a>, &'a Raw<'a>),
    Lam(Name, &'a Raw<'a>),
    App(&'a Raw<'a>, &'a Raw<'a>),
    Sigma(Name, &'a Raw<'a>, &'a Raw<'a>),
    Pair(&'a Raw<'a>, &'a Raw<'a>),
    Fst(&'a Raw<'a>),
    Snd(&'a Raw<'a>),
    Nat,
    Zero,
    Succ(&'a Raw<'a>),
    NatElim(&'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    VecTy(&'a Raw<'a>, &'a Raw<'a>),
    VNil(&'a Raw<'a>),
    VCons(&'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    VecElim(&'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    Eq(&'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    Refl(&'a Raw<'a>, &'a Raw<'a>),
    J(&'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    Let(Name, &'a Raw<'a>, &'a Raw<'a>, &'a Raw<'a>),
    Ann(&'a Raw<'a>, &'a Raw<'a>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Term<'a> {
    Var(Ix),
    Univ(u32),
    Pi(&'a Term<'a>, &'a Term<'a>),
    Lam(&'a Term<'a>),
    App(&'a Term<'a>, &'a Term<'a>),
    Sigma(&'a Term<'a>, &'a Term<'a>),
    Pair(&'a Term<'a>, &'a Term<'a>),
    Fst(&'a Term<'a>),
    Snd(&'a Term<'a>),
    Nat,
    Zero,
    Succ(&'a Term<'a>),
    NatElim(&'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>),
    VecTy(&'a Term<'a>, &'a Term<'a>),
    VNil(&'a Term<'a>),
    VCons(&'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>),
    VecElim(&'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>),
    Eq(&'a Term<'a>, &'a Term<'a>, &'a Term<'a>),
    Refl(&'a Term<'a>, &'a Term<'a>),
    J(&'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>, &'a Term<'a>),
    Let(&'a Term<'a>, &'a Term<'a>),
}
