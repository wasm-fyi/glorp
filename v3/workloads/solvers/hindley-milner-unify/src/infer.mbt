// ============================================================================
// Hindley-Milner Algorithm J Inference Engine over Functional ML AST
// ============================================================================

///|
pub enum BinOp {
  Add
  Sub
  Mul
  Eq
  Lt
  And
  StrCat
}

///|
pub enum Expr {
  EInt(Int)
  EBool(Bool)
  EStr(String)
  EVar(String)
  EBin(BinOp, Expr, Expr)
  ELam(String, Expr)
  EApp(Expr, Expr)
  ELet(String, Expr, Expr)
  ELetRec(String, Expr, Expr)
  EIf(Expr, Expr, Expr)
  EPair(Expr, Expr)
  EFst(Expr)
  ESnd(Expr)
  ENil
  ECons(Expr, Expr)
  EMatchList(Expr, Expr, String, String, Expr)
}

///|
pub struct Env {
  bindings : @hashmap.HashMap[String, Scheme]
}

///|
pub fn Env::empty() -> Env {
  { bindings: @hashmap.HashMap::from_array([]) }
}

///|
pub fn Env::bind(self : Env, name : String, scheme : Scheme) -> Env {
  let copy : @hashmap.HashMap[String, Scheme] = @hashmap.HashMap::from_array(
    [],
  )
  self.bindings.each(fn(k, v) { copy[k] = v })
  copy[name] = scheme
  { bindings: copy }
}

///|
pub fn build_prelude(ctx : TypeCtx) -> Env {
  let mut env = Env::empty()
  let add_poly = fn(name : String, build_fn : () -> Ty) -> Unit {
    let ty = build_fn()
    env = env.bind(name, ctx.generalize(-1, ty))
  }

  // id : forall a. a -> a
  add_poly("id", fn() {
    let a = ctx.fresh_var(0)
    TFun(a, a)
  })
  // const : forall a b. a -> b -> a
  add_poly("const", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    TFun(a, TFun(b, a))
  })
  // compose : forall a b c. (b -> c) -> (a -> b) -> a -> c
  add_poly("compose", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    let c = ctx.fresh_var(0)
    TFun(TFun(b, c), TFun(TFun(a, b), TFun(a, c)))
  })
  // flip : forall a b c. (a -> b -> c) -> b -> a -> c
  add_poly("flip", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    let c = ctx.fresh_var(0)
    TFun(TFun(a, TFun(b, c)), TFun(b, TFun(a, c)))
  })
  // fix : forall a. (a -> a) -> a
  add_poly("fix", fn() {
    let a = ctx.fresh_var(0)
    TFun(TFun(a, a), a)
  })
  // map : forall a b. (a -> b) -> [a] -> [b]
  add_poly("map", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    TFun(TFun(a, b), TFun(TList(a), TList(b)))
  })
  // foldl : forall a b. (b -> a -> b) -> b -> [a] -> b
  add_poly("foldl", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    TFun(TFun(b, TFun(a, b)), TFun(b, TFun(TList(a), b)))
  })
  // filter : forall a. (a -> Bool) -> [a] -> [a]
  add_poly("filter", fn() {
    let a = ctx.fresh_var(0)
    TFun(TFun(a, TBool), TFun(TList(a), TList(a)))
  })
  // zip : forall a b. [a] -> [b] -> [(a, b)]
  add_poly("zip", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    TFun(TList(a), TFun(TList(b), TList(TPair(a, b))))
  })
  // length : forall a. [a] -> Int
  add_poly("length", fn() {
    let a = ctx.fresh_var(0)
    TFun(TList(a), TInt)
  })
  // curry : forall a b c. ((a, b) -> c) -> a -> b -> c
  add_poly("curry", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    let c = ctx.fresh_var(0)
    TFun(TFun(TPair(a, b), c), TFun(a, TFun(b, c)))
  })
  // uncurry : forall a b c. (a -> b -> c) -> (a, b) -> c
  add_poly("uncurry", fn() {
    let a = ctx.fresh_var(0)
    let b = ctx.fresh_var(0)
    let c = ctx.fresh_var(0)
    TFun(TFun(a, TFun(b, c)), TFun(TPair(a, b), c))
  })
  env
}

///|
/// Infer the principal Hindley-Milner type of `expr` under `env` at `level`.
pub fn infer(
  ctx : TypeCtx,
  env : Env,
  level : Int,
  expr : Expr,
) -> Ty raise TypeError {
  match expr {
    EInt(_) => TInt
    EBool(_) => TBool
    EStr(_) => TStr
    EVar(name) =>
      match env.bindings.get(name) {
        Some(scheme) => ctx.instantiate(level, scheme)
        None => raise UnboundVar(name)
      }
    EBin(op, lhs, rhs) => {
      let tl = infer(ctx, env, level, lhs)
      let tr = infer(ctx, env, level, rhs)
      match op {
        Add | Sub | Mul => {
          ctx.unify(tl, TInt)
          ctx.unify(tr, TInt)
          TInt
        }
        Eq => {
          ctx.unify(tl, tr)
          TBool
        }
        Lt => {
          ctx.unify(tl, TInt)
          ctx.unify(tr, TInt)
          TBool
        }
        And => {
          ctx.unify(tl, TBool)
          ctx.unify(tr, TBool)
          TBool
        }
        StrCat => {
          ctx.unify(tl, TStr)
          ctx.unify(tr, TStr)
          TStr
        }
      }
    }
    ELam(param, body) => {
      let param_ty = ctx.fresh_var(level)
      let next_env = env.bind(param, { quant: [], body: param_ty })
      let ret_ty = infer(ctx, next_env, level, body)
      TFun(param_ty, ret_ty)
    }
    EApp(func, arg) => {
      let fun_ty = infer(ctx, env, level, func)
      let arg_ty = infer(ctx, env, level, arg)
      let ret_ty = ctx.fresh_var(level)
      ctx.unify(fun_ty, TFun(arg_ty, ret_ty))
      ret_ty
    }
    ELet(name, rhs, body) => {
      let rhs_ty = infer(ctx, env, level + 1, rhs)
      let scheme = ctx.generalize(level, rhs_ty)
      let next_env = env.bind(name, scheme)
      infer(ctx, next_env, level, body)
    }
    ELetRec(name, rhs, body) => {
      let rec_ty = ctx.fresh_var(level + 1)
      let rec_env = env.bind(name, { quant: [], body: rec_ty })
      let rhs_ty = infer(ctx, rec_env, level + 1, rhs)
      ctx.unify(rec_ty, rhs_ty)
      let scheme = ctx.generalize(level, rhs_ty)
      let next_env = env.bind(name, scheme)
      infer(ctx, next_env, level, body)
    }
    EIf(cond, then_e, else_e) => {
      let tc = infer(ctx, env, level, cond)
      ctx.unify(tc, TBool)
      let tt = infer(ctx, env, level, then_e)
      let te = infer(ctx, env, level, else_e)
      ctx.unify(tt, te)
      tt
    }
    EPair(a, b) => {
      let ta = infer(ctx, env, level, a)
      let tb = infer(ctx, env, level, b)
      TPair(ta, tb)
    }
    EFst(p) => {
      let tp = infer(ctx, env, level, p)
      let a = ctx.fresh_var(level)
      let b = ctx.fresh_var(level)
      ctx.unify(tp, TPair(a, b))
      a
    }
    ESnd(p) => {
      let tp = infer(ctx, env, level, p)
      let a = ctx.fresh_var(level)
      let b = ctx.fresh_var(level)
      ctx.unify(tp, TPair(a, b))
      b
    }
    ENil => {
      let elem = ctx.fresh_var(level)
      TList(elem)
    }
    ECons(hd, tl) => {
      let th = infer(ctx, env, level, hd)
      let tt = infer(ctx, env, level, tl)
      ctx.unify(tt, TList(th))
      tt
    }
    EMatchList(scrut, nil_br, h_name, t_name, cons_br) => {
      let ts = infer(ctx, env, level, scrut)
      let elem = ctx.fresh_var(level)
      ctx.unify(ts, TList(elem))
      let t_nil = infer(ctx, env, level, nil_br)
      let env1 = env.bind(h_name, { quant: [], body: elem })
      let env2 = env1.bind(t_name, { quant: [], body: TList(elem) })
      let t_cons = infer(ctx, env2, level, cons_br)
      ctx.unify(t_nil, t_cons)
      t_nil
    }
  }
}
