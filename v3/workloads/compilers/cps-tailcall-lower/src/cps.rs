use bumpalo::Bump;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BinOp {
    Add,
    Sub,
    Mul,
    Xor,
}

#[derive(Clone, Copy, Debug)]
pub enum DirectExpr<'a> {
    Lit(i32),
    Var(u32),
    Bin(BinOp, &'a DirectExpr<'a>, &'a DirectExpr<'a>),
    IfZero(&'a DirectExpr<'a>, &'a DirectExpr<'a>, &'a DirectExpr<'a>),
    Call(u32, &'a [DirectExpr<'a>]),
    Let(u32, &'a DirectExpr<'a>, &'a DirectExpr<'a>),
}

#[derive(Clone, Copy, Debug)]
pub struct DirectFn<'a> {
    pub id: u32,
    pub params: &'a [u32],
    pub body: &'a DirectExpr<'a>,
}

#[derive(Clone, Copy, Debug)]
pub enum CpsAtom {
    Lit(i32),
    Var(u32),
    ContRef(u32),
}

#[derive(Clone, Copy, Debug)]
pub enum CpsTerm<'a> {
    Halt(CpsAtom),
    LetPrim(u32, BinOp, CpsAtom, CpsAtom, &'a CpsTerm<'a>),
    LetCont(u32, u32, &'a CpsTerm<'a>, &'a CpsTerm<'a>),
    IfZero(CpsAtom, &'a CpsTerm<'a>, &'a CpsTerm<'a>),
    AppFn(u32, &'a [CpsAtom], CpsAtom),
    AppCont(u32, CpsAtom),
}

#[derive(Clone, Copy, Debug)]
pub struct CpsFn<'a> {
    pub id: u32,
    pub params: &'a [u32],
    pub cont_param: u32,
    pub body: &'a CpsTerm<'a>,
}

pub struct CpsState<'a> {
    pub arena: &'a Bump,
    pub next_var: u32,
    pub next_cont: u32,
}

impl<'a> CpsState<'a> {
    pub fn new(arena: &'a Bump) -> Self {
        Self { arena, next_var: 1000, next_cont: 1 }
    }

    fn fresh_var(&mut self) -> u32 {
        let v = self.next_var;
        self.next_var += 1;
        v
    }

    fn fresh_cont(&mut self) -> u32 {
        let k = self.next_cont;
        self.next_cont += 1;
        k
    }

    pub fn transform_fn(&mut self, df: &DirectFn<'a>) -> CpsFn<'a> {
        let k_param = self.fresh_cont();
        let body = self.cps_tail(df.body, CpsAtom::ContRef(k_param));
        CpsFn {
            id: df.id,
            params: df.params,
            cont_param: k_param,
            body,
        }
    }

    /* Danvy-Filinski one-pass tail-preserving CPS transform */
    fn cps_tail(&mut self, expr: &DirectExpr<'a>, cont: CpsAtom) -> &'a CpsTerm<'a> {
        match expr {
            DirectExpr::Lit(v) => self.apply_cont(cont, CpsAtom::Lit(*v)),
            DirectExpr::Var(id) => self.apply_cont(cont, CpsAtom::Var(*id)),
            DirectExpr::Bin(op, l, r) => {
                let res = self.fresh_var();
                let tail = self.apply_cont(cont, CpsAtom::Var(res));
                self.cps_val(l, &mut |st, la| {
                    st.cps_val(r, &mut |st2, ra| {
                        st2.arena.alloc(CpsTerm::LetPrim(res, *op, la, ra, tail))
                    })
                })
            }
            DirectExpr::IfZero(c, t, e) => {
                let bt = self.cps_tail(t, cont);
                let be = self.cps_tail(e, cont);
                self.cps_val(c, &mut |st, ca| {
                    st.arena.alloc(CpsTerm::IfZero(ca, bt, be))
                })
            }
            DirectExpr::Call(fn_id, args) => {
                self.cps_args(args, 0, SmallVec::new(), &mut |st, atoms| {
                    let slice = st.arena.alloc_slice_copy(&atoms);
                    st.arena.alloc(CpsTerm::AppFn(*fn_id, slice, cont))
                })
            }
            DirectExpr::Let(v, rhs, body) => {
                let cont_id = self.fresh_cont();
                let body_cps = self.cps_tail(body, cont);
                let rhs_cps = self.cps_tail(rhs, CpsAtom::ContRef(cont_id));
                self.arena.alloc(CpsTerm::LetCont(cont_id, *v, body_cps, rhs_cps))
            }
        }
    }

    fn cps_val(
        &mut self,
        expr: &DirectExpr<'a>,
        k: &mut dyn FnMut(&mut Self, CpsAtom) -> &'a CpsTerm<'a>,
    ) -> &'a CpsTerm<'a> {
        match expr {
            DirectExpr::Lit(v) => k(self, CpsAtom::Lit(*v)),
            DirectExpr::Var(id) => k(self, CpsAtom::Var(*id)),
            DirectExpr::Bin(op, l, r) => {
                let res = self.fresh_var();
                let next = k(self, CpsAtom::Var(res));
                self.cps_val(l, &mut |st, la| {
                    st.cps_val(r, &mut |st2, ra| {
                        st2.arena.alloc(CpsTerm::LetPrim(res, *op, la, ra, next))
                    })
                })
            }
            _ => {
                let cont_id = self.fresh_cont();
                let param = self.fresh_var();
                let k_body = k(self, CpsAtom::Var(param));
                let inner = self.cps_tail(expr, CpsAtom::ContRef(cont_id));
                self.arena.alloc(CpsTerm::LetCont(cont_id, param, k_body, inner))
            }
        }
    }

    fn cps_args(
        &mut self,
        args: &[DirectExpr<'a>],
        idx: usize,
        acc: SmallVec<[CpsAtom; 4]>,
        k: &mut dyn FnMut(&mut Self, SmallVec<[CpsAtom; 4]>) -> &'a CpsTerm<'a>,
    ) -> &'a CpsTerm<'a> {
        if idx >= args.len() {
            return k(self, acc);
        }
        self.cps_val(&args[idx], &mut |st, atom| {
            let mut next_acc = acc.clone();
            next_acc.push(atom);
            st.cps_args(args, idx + 1, next_acc, k)
        })
    }

    fn apply_cont(&self, cont: CpsAtom, arg: CpsAtom) -> &'a CpsTerm<'a> {
        match cont {
            CpsAtom::ContRef(kid) => self.arena.alloc(CpsTerm::AppCont(kid, arg)),
            _ => self.arena.alloc(CpsTerm::Halt(arg)),
        }
    }
}
