///|
pub enum Expr {
  ENum(Int64)
  EVar(String)
  ENeg(Expr)
  EBin(String, Expr, Expr)
  ELet(String, Expr, Expr)
  EIf(Expr, Expr, Expr)
  ELam(String, Expr)
  EApp(Expr, Expr)
}

///|
fn kw(word : String) -> Parser[String] {
  lexeme(seq_left(string_p(word), not_followed_by(satisfy(is_alnum_ch, "non-ident"))))
}

///|
fn is_expr_kw(s : String) -> Bool {
  match s {
    "let" | "in" | "if" | "then" | "else" | "fn" => true
    _ => false
  }
}

///|
fn expr_ident_p() -> Parser[String] {
  bind(ident_p(), fn(name) {
    if is_expr_kw(name) {
      fail_p("unexpected keyword " + name)
    } else {
      pure(name)
    }
  })
}

///|
pub fn expr_parser() -> Parser[Expr] {
  let rec_expr = delay_p(fn() { expr_parser() })

  let let_p = bind(kw("let"), fn(_) {
    bind(expr_ident_p(), fn(name) {
      bind(sym("="), fn(_) {
        bind(rec_expr, fn(rhs) {
          bind(kw("in"), fn(_) {
            map(rec_expr, fn(body) { ELet(name, rhs, body) })
          })
        })
      })
    })
  })

  let if_p = bind(kw("if"), fn(_) {
    bind(rec_expr, fn(cond) {
      bind(kw("then"), fn(_) {
        bind(rec_expr, fn(t) {
          bind(kw("else"), fn(_) { map(rec_expr, fn(e) { EIf(cond, t, e) }) })
        })
      })
    })
  })

  let lam_p = bind(kw("fn"), fn(_) {
    bind(expr_ident_p(), fn(param) {
      bind(sym("=>"), fn(_) { map(rec_expr, fn(body) { ELam(param, body) }) })
    })
  })

  let atom_p = choice([
    between(sym("("), sym(")"), rec_expr),
    map(int_lit_p(), fn(n) { ENum(n) }),
    map(expr_ident_p(), fn(v) { EVar(v) }),
  ])

  let app_p = chainl1(atom_p, pure(fn(f, arg) { EApp(f, arg) }))

  let unary_p = alt(
    seq_right(sym("-"), map(app_p, fn(e) { ENeg(e) })),
    app_p,
  )

  let pow_op = map(sym("^"), fn(_) { fn(a, b) { EBin("^", a, b) } })
  let pow_p = chainr1(unary_p, pow_op)

  let mul_op = alt(
    map(sym("*"), fn(_) { fn(a, b) { EBin("*", a, b) } }),
    map(sym("/"), fn(_) { fn(a, b) { EBin("/", a, b) } }),
  )
  let term_p = chainl1(pow_p, mul_op)

  let add_op = alt(
    map(sym("+"), fn(_) { fn(a, b) { EBin("+", a, b) } }),
    map(sym("-"), fn(_) { fn(a, b) { EBin("-", a, b) } }),
  )
  let arith_p = chainl1(term_p, add_op)

  let cmp_op = choice([
    map(sym("=="), fn(_) { fn(a, b) { EBin("==", a, b) } }),
    map(sym("<="), fn(_) { fn(a, b) { EBin("<=", a, b) } }),
    map(sym("<"), fn(_) { fn(a, b) { EBin("<", a, b) } }),
    map(sym(">"), fn(_) { fn(a, b) { EBin(">", a, b) } }),
  ])
  let cmp_p = chainl1(arith_p, cmp_op)

  choice([let_p, if_p, lam_p, cmp_p])
}

///|
pub fn parse_expr_program(src : String) -> ParseResult[Expr] {
  let full = seq_right(skip_ws(), seq_left(expr_parser(), eof_p()))
  full.parse(src)
}

///|
pub enum EvalVal {
  VInt(Int64)
  VClosure(String, Expr, EnvNode?)
}

///|
pub struct EnvNode {
  name : String
  val : EvalVal
  next : EnvNode?
}

///|
fn lookup_env(env : EnvNode?, name : String) -> EvalVal {
  let mut cur = env
  while true {
    match cur {
      None => return VInt(0L)
      Some(node) =>
        if node.name == name {
          return node.val
        } else {
          cur = node.next
        }
    }
  }
  VInt(0L)
}

///|
fn pow_i64(base : Int64, exp : Int64) -> Int64 {
  if exp <= 0L {
    return 1L
  }
  let mut r = 1L
  let mut b = base
  let mut e = exp
  while e > 0L {
    if (e & 1L) != 0L {
      r *= b
    }
    b *= b
    e = e >> 1
  }
  r
}

///|
pub fn eval_expr(expr : Expr, env : EnvNode?, fuel : Int) -> EvalVal {
  if fuel <= 0 {
    return VInt(0L)
  }
  match expr {
    ENum(n) => VInt(n)
    EVar(x) => lookup_env(env, x)
    ENeg(e) =>
      match eval_expr(e, env, fuel - 1) {
        VInt(n) => VInt(-n)
        other => other
      }
    EBin(op, l, r) => {
      let lv = match eval_expr(l, env, fuel - 1) {
        VInt(n) => n
        _ => 0L
      }
      let rv = match eval_expr(r, env, fuel - 1) {
        VInt(n) => n
        _ => 0L
      }
      let res = match op {
        "+" => lv + rv
        "-" => lv - rv
        "*" => lv * rv
        "/" => if rv != 0L { lv / rv } else { 0L }
        "^" => pow_i64(lv, rv)
        "==" => if lv == rv { 1L } else { 0L }
        "<" => if lv < rv { 1L } else { 0L }
        "<=" => if lv <= rv { 1L } else { 0L }
        ">" => if lv > rv { 1L } else { 0L }
        _ => 0L
      }
      VInt(res)
    }
    ELet(name, rhs, body) => {
      let v = eval_expr(rhs, env, fuel - 1)
      let nenv : EnvNode = { name, val: v, next: env }
      eval_expr(body, Some(nenv), fuel - 1)
    }
    EIf(c, t, e) =>
      match eval_expr(c, env, fuel - 1) {
        VInt(v) if v != 0L => eval_expr(t, env, fuel - 1)
        _ => eval_expr(e, env, fuel - 1)
      }
    ELam(p, body) => VClosure(p, body, env)
    EApp(f, a) => {
      let fv = eval_expr(f, env, fuel - 1)
      let av = eval_expr(a, env, fuel - 1)
      match fv {
        VClosure(p, body, cenv) => {
          let nenv : EnvNode = { name: p, val: av, next: cenv }
          eval_expr(body, Some(nenv), fuel - 1)
        }
        _ => VInt(0L)
      }
    }
  }
}
