fn env_lookup(env : Env, sym : Int) -> Value {
  let mut cur = env
  while true {
    match cur {
      Empty => return VErr(1)
      Bind(k, v, rest) =>
        if k == sym {
          return v
        } else {
          cur = rest
        }
    }
  }
  VErr(1)
}

fn eval_binop(op : BinOp, lhs : Value, rhs : Value) -> Value {
  match (lhs, rhs) {
    (VInt(a), VInt(b)) =>
      match op {
        Add => VInt(a + b)
        Sub => VInt(a - b)
        Mul => VInt(a * b)
        Div => if b == 0 { VInt(0) } else { VInt(a / b) }
        Mod => if b == 0 { VInt(0) } else { VInt(a % b) }
        Eq => VBool(a == b)
        Lt => VBool(a < b)
        Gt => VBool(a > b)
        BitXor => VInt(a ^ b)
        BitAnd => VInt(a & b)
      }
    (VBool(a), VBool(b)) =>
      match op {
        Eq => VBool(a == b)
        _ => VErr(2)
      }
    _ => VErr(3)
  }
}

pub fn eval(expr : Expr, env : Env) -> Value {
  match expr {
    IntLit(n) => VInt(n)
    BoolLit(b) => VBool(b)
    Var(sym) => env_lookup(env, sym)
    Bin(op, l, r) => {
      let lv = eval(l, env)
      let rv = eval(r, env)
      eval_binop(op, lv, rv)
    }
    If(cond, t_br, e_br) =>
      match eval(cond, env) {
        VBool(true) => eval(t_br, env)
        VBool(false) => eval(e_br, env)
        _ => VErr(4)
      }
    Let(name, rhs, body) => {
      let v = eval(rhs, env)
      eval(body, Bind(name, v, env))
    }
    LetRec(fn_name, param, fn_body, in_expr) => {
      let clos = VRecClosure(fn_name, param, fn_body, env)
      eval(in_expr, Bind(fn_name, clos, env))
    }
    Lam(param, body) => VClosure(param, body, env)
    App(fn_expr, arg_expr) => {
      let fv = eval(fn_expr, env)
      let av = eval(arg_expr, env)
      apply_val(fv, av)
    }
    Pair(a, b) => {
      let va = eval(a, env)
      let vb = eval(b, env)
      VPair(va, vb)
    }
    Fst(p) =>
      match eval(p, env) {
        VPair(a, _) => a
        _ => VErr(5)
      }
    Snd(p) =>
      match eval(p, env) {
        VPair(_, b) => b
        _ => VErr(6)
      }
    Nil => VNil
    Cons(h, t) => {
      let vh = eval(h, env)
      let vt = eval(t, env)
      VCons(vh, vt)
    }
    MatchList(scrut, nil_br, h_sym, t_sym, cons_br) =>
      match eval(scrut, env) {
        VNil => eval(nil_br, env)
        VCons(h, t) => eval(cons_br, Bind(t_sym, t, Bind(h_sym, h, env)))
        _ => VErr(7)
      }
  }
}

fn apply_val(fv : Value, av : Value) -> Value {
  match fv {
    VClosure(param, body, captured) => eval(body, Bind(param, av, captured))
    VRecClosure(self_name, param, body, captured) => {
      let self_env = Bind(self_name, fv, captured)
      eval(body, Bind(param, av, self_env))
    }
    _ => VErr(8)
  }
}

fn hash_mix(h : Int, v : Int) -> Int {
  let x = h ^ v
  let m = x * 16777619
  m ^ (m.reinterpret_as_uint() >> 13).reinterpret_as_int()
}

fn hash_value(val : Value, acc : Int) -> Int {
  match val {
    VInt(n) => hash_mix(acc, n)
    VBool(true) => hash_mix(acc, 0x55AA55AA)
    VBool(false) => hash_mix(acc, 0x22112211)
    VNil => hash_mix(acc, 0x13579BDF)
    VCons(h, t) => {
      let a1 = hash_value(h, hash_mix(acc, 0xC055))
      hash_value(t, a1)
    }
    VPair(a, b) => {
      let a1 = hash_value(a, hash_mix(acc, 0x7A17))
      hash_value(b, a1)
    }
    VClosure(p, _, _) => hash_mix(acc, p ^ 0x3333)
    VRecClosure(s, p, _, _) => hash_mix(acc, s * 31 + p)
    VErr(code) => hash_mix(acc, -code - 1000)
  }
}

// Symbol IDs for embedded mini-ML programs
let sym_f : Int = 1
let sym_g : Int = 2
let sym_x : Int = 3
let sym_y : Int = 4
let sym_z : Int = 5
let sym_n : Int = 6
let sym_xs : Int = 7
let sym_h : Int = 8
let sym_t : Int = 9
let sym_acc : Int = 10
let sym_map : Int = 11
let sym_fold : Int = 12
let sym_filter : Int = 13
let sym_gen : Int = 14
let sym_insert : Int = 15
let sym_isort : Int = 16
let sym_compose : Int = 17
let sym_iter : Int = 18
let sym_zip : Int = 19
let sym_rev : Int = 20
let sym_seed : Int = 21
let sym_ys : Int = 22
let sym_yh : Int = 23
let sym_yt : Int = 24
let sym_sorted : Int = 25
let sym_mapped : Int = 26
let sym_filtered : Int = 27
let sym_fib : Int = 28

fn build_ml_suite(seed_val : Int, list_len : Int) -> Expr {
  // let rec gen n = fn seed -> if n == 0 then [] else let next = (seed * 1103515245 + 12345) & 0x7FFFFFFF in (next % 997) :: gen (n - 1) next
  let gen_body = Lam(
    sym_seed,
    If(
      Bin(Eq, Var(sym_n), IntLit(0)),
      Nil,
      Let(
        sym_x,
        Bin(
          BitAnd,
          Bin(Add, Bin(Mul, Var(sym_seed), IntLit(1103515245)), IntLit(12345)),
          IntLit(0x7FFFFFFF),
        ),
        Cons(
          Bin(Mod, Var(sym_x), IntLit(997)),
          app2(Var(sym_gen), Bin(Sub, Var(sym_n), IntLit(1)), Var(sym_x)),
        ),
      ),
    ),
  )

  // let rec map f = fn xs -> match xs { [] => [], h :: t => (f h) :: map f t }
  let map_body = Lam(
    sym_xs,
    MatchList(
      Var(sym_xs),
      Nil,
      sym_h,
      sym_t,
      Cons(App(Var(sym_f), Var(sym_h)), app2(Var(sym_map), Var(sym_f), Var(sym_t))),
    ),
  )

  // let rec filter f = fn xs -> match xs { [] => [], h :: t => if f h then h :: filter f t else filter f t }
  let filter_body = Lam(
    sym_xs,
    MatchList(
      Var(sym_xs),
      Nil,
      sym_h,
      sym_t,
      If(
        App(Var(sym_f), Var(sym_h)),
        Cons(Var(sym_h), app2(Var(sym_filter), Var(sym_f), Var(sym_t))),
        app2(Var(sym_filter), Var(sym_f), Var(sym_t)),
      ),
    ),
  )

  // let rec fold f = fn acc -> fn xs -> match xs { [] => acc, h :: t => fold f (f acc h) t }
  let fold_body = lam2(
    sym_acc,
    sym_xs,
    MatchList(
      Var(sym_xs),
      Var(sym_acc),
      sym_h,
      sym_t,
      app3(Var(sym_fold), Var(sym_f), app2(Var(sym_f), Var(sym_acc), Var(sym_h)), Var(sym_t)),
    ),
  )

  // let rec insert x = fn xs -> match xs { [] => [x], h :: t => if x < h then x :: h :: t else h :: insert x t }
  let insert_body = Lam(
    sym_xs,
    MatchList(
      Var(sym_xs),
      Cons(Var(sym_x), Nil),
      sym_h,
      sym_t,
      If(
        Bin(Lt, Var(sym_x), Var(sym_h)),
        Cons(Var(sym_x), Cons(Var(sym_h), Var(sym_t))),
        Cons(Var(sym_h), app2(Var(sym_insert), Var(sym_x), Var(sym_t))),
      ),
    ),
  )

  // let rec isort xs = match xs { [] => [], h :: t => insert h (isort t) }
  let isort_body = MatchList(
    Var(sym_xs),
    Nil,
    sym_h,
    sym_t,
    app2(Var(sym_insert), Var(sym_h), App(Var(sym_isort), Var(sym_t))),
  )

  // let rec rev acc = fn xs -> match xs { [] => acc, h :: t => rev (h :: acc) t }
  let rev_body = Lam(
    sym_xs,
    MatchList(
      Var(sym_xs),
      Var(sym_acc),
      sym_h,
      sym_t,
      app2(Var(sym_rev), Cons(Var(sym_h), Var(sym_acc)), Var(sym_t)),
    ),
  )

  // let rec zip xs = fn ys -> match xs { [] => [], h :: t => match ys { [] => [], yh :: yt => (h, yh) :: zip t yt } }
  let zip_body = Lam(
    sym_ys,
    MatchList(
      Var(sym_xs),
      Nil,
      sym_h,
      sym_t,
      MatchList(
        Var(sym_ys),
        Nil,
        sym_yh,
        sym_yt,
        Cons(Pair(Var(sym_h), Var(sym_yh)), app2(Var(sym_zip), Var(sym_t), Var(sym_yt))),
      ),
    ),
  )

  // let compose = fn f -> fn g -> fn x -> f (g x)
  let compose_expr = lam3(sym_f, sym_g, sym_x, App(Var(sym_f), App(Var(sym_g), Var(sym_x))))

  // let rec iter n = fn f -> fn x -> if n == 0 then x else iter (n - 1) f (f x)
  let iter_body = lam2(
    sym_f,
    sym_x,
    If(
      Bin(Eq, Var(sym_n), IntLit(0)),
      Var(sym_x),
      app3(Var(sym_iter), Bin(Sub, Var(sym_n), IntLit(1)), Var(sym_f), App(Var(sym_f), Var(sym_x))),
    ),
  )

  // let rec fib n = if n < 2 then n else fib (n - 1) + fib (n - 2)
  let fib_body = If(
    Bin(Lt, Var(sym_n), IntLit(2)),
    Var(sym_n),
    Bin(
      Add,
      App(Var(sym_fib), Bin(Sub, Var(sym_n), IntLit(1))),
      App(Var(sym_fib), Bin(Sub, Var(sym_n), IntLit(2))),
    ),
  )

  // Pipeline:
  //   let data = gen list_len seed_val in
  //   let sorted = isort data in
  //   let tr = compose (fn x -> (x * 7 + 13) % 1009) (fn x -> x ^ 0x5A) in
  //   let mapped = map (fn x -> iter 3 tr x) sorted in
  //   let filtered = filter (fn x -> (x % 3) != 0) mapped in
  //   let zipped = zip filtered (rev [] sorted) in
  //   let folded = fold (fn acc -> fn p -> (acc * 31 + fst p * 3 + snd p) & 0x3FFFFFFF) (fib 15) zipped in
  //   (folded, filtered)
  let tr_fn = app2(
    Var(sym_compose),
    Lam(
      sym_x,
      If(
        Bin(Eq, BoolLit(true), Bin(Gt, Var(sym_x), IntLit(10))),
        Bin(Mod, Bin(Add, Bin(Mul, Bin(Div, Bin(Add, Var(sym_x), IntLit(3)), IntLit(2)), IntLit(7)), IntLit(13)), IntLit(1009)),
        Bin(Mod, Bin(Add, Bin(Mul, Var(sym_x), IntLit(7)), IntLit(13)), IntLit(1009)),
      ),
    ),
    Lam(sym_x, Bin(BitXor, Var(sym_x), IntLit(0x5A))),
  )

  let fold_step = lam2(
    sym_acc,
    sym_y,
    Bin(
      BitAnd,
      Bin(
        Add,
        Bin(Mul, Var(sym_acc), IntLit(31)),
        Bin(Add, Bin(Mul, Fst(Var(sym_y)), IntLit(3)), Snd(Var(sym_y))),
      ),
      IntLit(0x3FFFFFFF),
    ),
  )

  let pipeline = Let(
    sym_xs,
    app2(Var(sym_gen), IntLit(list_len), IntLit(seed_val)),
    Let(
      sym_sorted,
      App(Var(sym_isort), Var(sym_xs)),
      Let(
        sym_g,
        tr_fn,
        Let(
          sym_mapped,
          app2(Var(sym_map), Lam(sym_x, app3(Var(sym_iter), IntLit(3), Var(sym_g), Var(sym_x))), Var(sym_sorted)),
          Let(
            sym_filtered,
            app2(
              Var(sym_filter),
              Lam(sym_x, Bin(Gt, Bin(Mod, Var(sym_x), IntLit(3)), IntLit(0))),
              Var(sym_mapped),
            ),
            Let(
              sym_z,
              app2(Var(sym_zip), Var(sym_filtered), app2(Var(sym_rev), Nil, Var(sym_sorted))),
              Pair(
                app3(Var(sym_fold), fold_step, App(Var(sym_fib), IntLit(14)), Var(sym_z)),
                Var(sym_filtered),
              ),
            ),
          ),
        ),
      ),
    ),
  )

  LetRec(
    sym_gen,
    sym_n,
    gen_body,
    LetRec(
      sym_map,
      sym_f,
      map_body,
      LetRec(
        sym_filter,
        sym_f,
        filter_body,
        LetRec(
          sym_fold,
          sym_f,
          fold_body,
          LetRec(
            sym_insert,
            sym_x,
            insert_body,
            LetRec(
              sym_isort,
              sym_xs,
              isort_body,
              LetRec(
                sym_rev,
                sym_acc,
                rev_body,
                LetRec(
                  sym_zip,
                  sym_xs,
                  zip_body,
                  Let(
                    sym_compose,
                    compose_expr,
                    LetRec(
                      sym_iter,
                      sym_n,
                      iter_body,
                      LetRec(sym_fib, sym_n, fib_body, pipeline),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  )
}

pub fn benchmark() -> Int {
  let mut acc = 0x811C9DC5
  let mut round = 0
  while round < 4 {
    let seed = 1337 + round * 7919
    let len = 36 + round * 6
    let prog = build_ml_suite(seed, len)
    let result = eval(prog, Empty)
    acc = hash_value(result, acc)
    round = round + 1
  }
  acc
}
