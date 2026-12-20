// CEL Closure-Compiled AST VM with WasmGC typed function references, lexical environments,
// commutative error-absorbing short-circuit logic, and native exception traps

priv struct CelEnv {
  vars : @hashmap.HashMap[String, CelVal]
  parent : CelEnv?
}

fn CelEnv::new(vars : @hashmap.HashMap[String, CelVal]) -> CelEnv {
  { vars, parent: None }
}

fn CelEnv::with_binding(self : CelEnv, name : String, val : CelVal) -> CelEnv {
  let m = @hashmap.new(capacity=4)
  m.set(name, val)
  { vars: m, parent: Some(self) }
}

fn CelEnv::lookup(self : CelEnv, name : String) -> CelVal raise CelRuntimeError {
  match self.vars.get(name) {
    Some(v) => v
    None =>
      match self.parent {
        Some(p) => p.lookup(name)
        None => raise NoSuchIdent(name)
      }
  }
}

priv enum EvalOutcome {
  OkVal(CelVal)
  ErrVal(CelRuntimeError)
}

fn try_eval_fn(
  f : (CelEnv) -> CelVal raise CelRuntimeError,
  env : CelEnv,
) -> EvalOutcome {
  try OkVal(f(env)) catch {
    e => ErrVal(e)
  }
}

// Compile AST into WasmGC closure tree (typed function references: (CelEnv) -> CelVal raise CelRuntimeError)
fn compile_ast(e : CelExpr) -> (CelEnv) -> CelVal raise CelRuntimeError {
  match e {
    ELitNull => fn(_env) { cel_null() }
    ELitBool(b) => fn(_env) { cel_bool(b) }
    ELitInt(n) => fn(_env) { VInt(n) }
    ELitUint(u) => fn(_env) { VUint(u) }
    ELitDouble(d) => fn(_env) { VDouble(d) }
    ELitString(s) => fn(_env) { VString(s) }
    ELitBytes(bs) => fn(_env) { VBytes(bs) }
    EIdent(name) => fn(env) { env.lookup(name) }
    EUnary(op, inner) => {
      let cf = compile_ast(inner)
      match op {
        OpNot => fn(env) { cel_bool(!cf(env).as_bool()) }
        OpNeg =>
          fn(env) {
            match cf(env) {
              VInt(n) => VInt(-n)
              VDouble(d) => VDouble(-d)
              _ => raise NoSuchOverload("unary -")
            }
          }
      }
    }
    EBinary(OpAnd, l, r) => {
      // CEL commutative error-absorbing short-circuit &&:
      // false && <error> => false; <error> && false => false
      let lf = compile_ast(l)
      let rf = compile_ast(r)
      fn(env) {
        match try_eval_fn(lf, env) {
          OkVal(lv) => {
            let lb = lv.as_bool()
            if !lb {
              return cel_bool(false)
            }
            let rv = rf(env)
            cel_bool(rv.as_bool())
          }
          ErrVal(le) =>
            match try_eval_fn(rf, env) {
              OkVal(rv) => {
                let rb = rv.as_bool()
                if !rb {
                  cel_bool(false)
                } else {
                  raise le
                }
              }
              ErrVal(_) => raise le
            }
        }
      }
    }
    EBinary(OpOr, l, r) => {
      // CEL commutative error-absorbing short-circuit ||:
      // true || <error> => true; <error> || true => true
      let lf = compile_ast(l)
      let rf = compile_ast(r)
      fn(env) {
        match try_eval_fn(lf, env) {
          OkVal(lv) => {
            let lb = lv.as_bool()
            if lb {
              return cel_bool(true)
            }
            let rv = rf(env)
            cel_bool(rv.as_bool())
          }
          ErrVal(le) =>
            match try_eval_fn(rf, env) {
              OkVal(rv) => {
                let rb = rv.as_bool()
                if rb {
                  cel_bool(true)
                } else {
                  raise le
                }
              }
              ErrVal(_) => raise le
            }
        }
      }
    }
    EBinary(op, l, r) => {
      let lf = compile_ast(l)
      let rf = compile_ast(r)
      fn(env) {
        let lv = lf(env)
        let rv = rf(env)
        eval_binary(op, lv, rv)
      }
    }
    ETernary(c, t, f) => {
      let cf = compile_ast(c)
      let tf = compile_ast(t)
      let ff = compile_ast(f)
      fn(env) {
        if cf(env).as_bool() {
          tf(env)
        } else {
          ff(env)
        }
      }
    }
    ESelect(target, field, test_only) => {
      let tf = compile_ast(target)
      fn(env) {
        let tv = tf(env)
        match tv {
          VMessage(_, fields) =>
            match fields.get(field) {
              Some(v) =>
                if test_only {
                  match v {
                    VSmall(TagNull) => cel_bool(false)
                    _ => cel_bool(true)
                  }
                } else {
                  v
                }
              None =>
                if test_only {
                  cel_bool(false)
                } else {
                  raise NoSuchField(field)
                }
            }
          VMap(m) =>
            match m.get(field) {
              Some(v) => if test_only { cel_bool(true) } else { v }
              None =>
                if test_only {
                  cel_bool(false)
                } else {
                  raise NoSuchKey(field)
                }
            }
          _ => raise TypeMismatch("select target is not message or map")
        }
      }
    }
    EIndex(target, idx) => {
      let tf = compile_ast(target)
      let idxf = compile_ast(idx)
      fn(env) {
        let tv = tf(env)
        let iv = idxf(env)
        match (tv, iv) {
          (VList(xs), VInt(n)) => {
            let i = n.to_int()
            if i < 0 || i >= xs.length() {
              raise IndexOutOfBounds(i)
            }
            xs[i]
          }
          (VMap(m), VString(k)) =>
            match m.get(k) {
              Some(v) => v
              None => raise NoSuchKey(k)
            }
          (VMessage(_, m), VString(k)) =>
            match m.get(k) {
              Some(v) => v
              None => raise NoSuchField(k)
            }
          _ => raise NoSuchOverload("index")
        }
      }
    }
    ECall(name, args) => {
      let cargs : Array[(CelEnv) -> CelVal raise CelRuntimeError] = []
      for i = 0; i < args.length(); i = i + 1 {
        cargs.push(compile_ast(args[i]))
      }
      fn(env) {
        let vals : Array[CelVal] = []
        for i = 0; i < cargs.length(); i = i + 1 {
          vals.push((cargs[i])(env))
        }
        eval_global_call(name, vals)
      }
    }
    EMethodCall(target, name, args) => {
      let tf = compile_ast(target)
      let cargs : Array[(CelEnv) -> CelVal raise CelRuntimeError] = []
      for i = 0; i < args.length(); i = i + 1 {
        cargs.push(compile_ast(args[i]))
      }
      fn(env) {
        let tv = tf(env)
        let vals : Array[CelVal] = []
        for i = 0; i < cargs.length(); i = i + 1 {
          vals.push((cargs[i])(env))
        }
        eval_method_call(tv, name, vals)
      }
    }
    EList(elems) => {
      let celems : Array[(CelEnv) -> CelVal raise CelRuntimeError] = []
      for i = 0; i < elems.length(); i = i + 1 {
        celems.push(compile_ast(elems[i]))
      }
      fn(env) {
        let out : Array[CelVal] = []
        for i = 0; i < celems.length(); i = i + 1 {
          out.push((celems[i])(env))
        }
        VList(out)
      }
    }
    EMap(pairs) => {
      let cpairs : Array[((CelEnv) -> CelVal raise CelRuntimeError, (CelEnv) -> CelVal raise CelRuntimeError)] = []
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, v) = pairs[i]
        cpairs.push((compile_ast(k), compile_ast(v)))
      }
      fn(env) {
        let m = @hashmap.new(capacity=cpairs.length())
        for i = 0; i < cpairs.length(); i = i + 1 {
          let (kf, vf) = cpairs[i]
          let k = kf(env).as_string()
          let v = vf(env)
          m.set(k, v)
        }
        VMap(m)
      }
    }
    EMessage(schema, fields) => {
      let cfields : Array[(String, (CelEnv) -> CelVal raise CelRuntimeError)] = []
      for i = 0; i < fields.length(); i = i + 1 {
        let (fname, fexpr) = fields[i]
        cfields.push((fname, compile_ast(fexpr)))
      }
      fn(env) {
        let m = @hashmap.new(capacity=cfields.length())
        for i = 0; i < cfields.length(); i = i + 1 {
          let (fname, ff) = cfields[i]
          m.set(fname, ff(env))
        }
        VMessage(schema, m)
      }
    }
    EComprehension(kind, rng, vname, pred, opt_tf) => {
      let rf = compile_ast(rng)
      let pf = compile_ast(pred)
      let otf : ((CelEnv) -> CelVal raise CelRuntimeError)? = match opt_tf {
        Some(tf) => Some(compile_ast(tf))
        None => None
      }
      fn(env) {
        let rv = rf(env)
        let items : Array[CelVal] = match rv {
          VList(xs) => xs
          VMap(m) => {
            let ks : Array[String] = []
            m.each(fn(k, _v) { ks.push(k) })
            ks.sort()
            let out : Array[CelVal] = []
            for i = 0; i < ks.length(); i = i + 1 {
              out.push(VString(ks[i]))
            }
            out
          }
          _ => raise TypeMismatch("comprehension range must be list or map")
        }
        match kind {
          CompAll => {
            // Commutative error absorption: if any item evaluates to false, result is false!
            let mut first_err : CelRuntimeError? = None
            for i = 0; i < items.length(); i = i + 1 {
              let child = env.with_binding(vname, items[i])
              match try_eval_fn(pf, child) {
                OkVal(v) => {
                  if !v.as_bool() {
                    return cel_bool(false)
                  }
                }
                ErrVal(e) =>
                  match first_err {
                    None => first_err = Some(e)
                    Some(_) => ()
                  }
              }
            }
            match first_err {
              Some(e) => raise e
              None => cel_bool(true)
            }
          }
          CompExists => {
            // Commutative error absorption: if any item evaluates to true, result is true!
            let mut first_err : CelRuntimeError? = None
            for i = 0; i < items.length(); i = i + 1 {
              let child = env.with_binding(vname, items[i])
              match try_eval_fn(pf, child) {
                OkVal(v) => {
                  if v.as_bool() {
                    return cel_bool(true)
                  }
                }
                ErrVal(e) =>
                  match first_err {
                    None => first_err = Some(e)
                    Some(_) => ()
                  }
              }
            }
            match first_err {
              Some(e) => raise e
              None => cel_bool(false)
            }
          }
          CompExistsOne => {
            let mut count = 0
            for i = 0; i < items.length(); i = i + 1 {
              let child = env.with_binding(vname, items[i])
              if pf(child).as_bool() {
                count = count + 1
              }
            }
            cel_bool(count == 1)
          }
          CompFilter => {
            let out : Array[CelVal] = []
            for i = 0; i < items.length(); i = i + 1 {
              let child = env.with_binding(vname, items[i])
              if pf(child).as_bool() {
                out.push(items[i])
              }
            }
            VList(out)
          }
          CompMap => {
            let out : Array[CelVal] = []
            match otf {
              Some(tf) =>
                for i = 0; i < items.length(); i = i + 1 {
                  let child = env.with_binding(vname, items[i])
                  if pf(child).as_bool() {
                    out.push(tf(child))
                  }
                }
              None =>
                for i = 0; i < items.length(); i = i + 1 {
                  let child = env.with_binding(vname, items[i])
                  out.push(pf(child))
                }
            }
            VList(out)
          }
        }
      }
    }
  }
}

fn eval_binary(op : BinOp, lv : CelVal, rv : CelVal) -> CelVal raise CelRuntimeError {
  match op {
    OpEq => cel_bool(cel_equals(lv, rv))
    OpNe => cel_bool(!cel_equals(lv, rv))
    OpLt => cel_bool(cel_compare(lv, rv) < 0)
    OpLe => cel_bool(cel_compare(lv, rv) <= 0)
    OpGt => cel_bool(cel_compare(lv, rv) > 0)
    OpGe => cel_bool(cel_compare(lv, rv) >= 0)
    OpIn =>
      match rv {
        VList(xs) => {
          for i = 0; i < xs.length(); i = i + 1 {
            if cel_equals(lv, xs[i]) {
              return cel_bool(true)
            }
          }
          cel_bool(false)
        }
        VMap(m) => {
          let k = lv.as_string()
          match m.get(k) {
            Some(_) => cel_bool(true)
            None => cel_bool(false)
          }
        }
        _ => raise NoSuchOverload("in")
      }
    OpAdd =>
      match (lv, rv) {
        (VInt(a), VInt(b)) => VInt(a + b)
        (VUint(a), VUint(b)) => VUint(a + b)
        (VDouble(a), VDouble(b)) => VDouble(a + b)
        (VInt(a), VDouble(b)) => VDouble(a.to_double() + b)
        (VDouble(a), VInt(b)) => VDouble(a + b.to_double())
        (VString(a), VString(b)) => VString(a + b)
        (VTimestamp(ts), VDuration(ms)) => VTimestamp(ts + ms / 1000L)
        (VDuration(ms), VTimestamp(ts)) => VTimestamp(ts + ms / 1000L)
        (VDuration(a), VDuration(b)) => VDuration(a + b)
        (VList(a), VList(b)) => {
          let out : Array[CelVal] = []
          for i = 0; i < a.length(); i = i + 1 {
            out.push(a[i])
          }
          for i = 0; i < b.length(); i = i + 1 {
            out.push(b[i])
          }
          VList(out)
        }
        _ => raise NoSuchOverload("+")
      }
    OpSub =>
      match (lv, rv) {
        (VInt(a), VInt(b)) => VInt(a - b)
        (VUint(a), VUint(b)) => VUint(a - b)
        (VDouble(a), VDouble(b)) => VDouble(a - b)
        (VTimestamp(ts), VDuration(ms)) => VTimestamp(ts - ms / 1000L)
        (VTimestamp(a), VTimestamp(b)) => VDuration((a - b) * 1000L)
        (VDuration(a), VDuration(b)) => VDuration(a - b)
        _ => raise NoSuchOverload("-")
      }
    OpMul =>
      match (lv, rv) {
        (VInt(a), VInt(b)) => VInt(a * b)
        (VUint(a), VUint(b)) => VUint(a * b)
        (VDouble(a), VDouble(b)) => VDouble(a * b)
        (VInt(a), VDouble(b)) => VDouble(a.to_double() * b)
        (VDouble(a), VInt(b)) => VDouble(a * b.to_double())
        _ => raise NoSuchOverload("*")
      }
    OpDiv =>
      match (lv, rv) {
        (VInt(a), VInt(b)) => {
          if b == 0L {
            raise DivisionByZero
          }
          VInt(a / b)
        }
        (VUint(a), VUint(b)) => {
          if b == 0UL {
            raise DivisionByZero
          }
          VUint(a / b)
        }
        (VDouble(a), VDouble(b)) => {
          if b == 0.0 {
            raise DivisionByZero
          }
          VDouble(a / b)
        }
        (VInt(a), VDouble(b)) => {
          if b == 0.0 {
            raise DivisionByZero
          }
          VDouble(a.to_double() / b)
        }
        (VDouble(a), VInt(b)) => {
          if b == 0L {
            raise DivisionByZero
          }
          VDouble(a / b.to_double())
        }
        _ => raise NoSuchOverload("/")
      }
    OpMod =>
      match (lv, rv) {
        (VInt(a), VInt(b)) => {
          if b == 0L {
            raise DivisionByZero
          }
          VInt(a % b)
        }
        (VUint(a), VUint(b)) => {
          if b == 0UL {
            raise DivisionByZero
          }
          VUint(a % b)
        }
        _ => raise NoSuchOverload("%")
      }
    _ => raise NoSuchOverload("binary")
  }
}

fn eval_global_call(name : String, args : Array[CelVal]) -> CelVal raise CelRuntimeError {
  match name {
    "size" => {
      if args.length() != 1 {
        raise InvalidArgument("size expects 1 arg")
      }
      match args[0] {
        VString(s) => VInt(s.length().to_int64())
        VBytes(bs) => VInt(bs.length().to_int64())
        VList(xs) => VInt(xs.length().to_int64())
        VMap(m) => VInt(m.size().to_int64())
        _ => raise NoSuchOverload("size")
      }
    }
    "int" => {
      if args.length() != 1 {
        raise InvalidArgument("int expects 1 arg")
      }
      match args[0] {
        VInt(n) => VInt(n)
        VUint(u) => VInt(u.reinterpret_as_int64())
        VDouble(d) => VInt(d.to_int64())
        VTimestamp(ts) => VInt(ts)
        VString(s) => {
          let mut neg = false
          let mut i = 0
          if s.length() > 0 && s.code_unit_at(0).to_int() == 45 {
            neg = true
            i = 1
          }
          let mut acc : Int64 = 0L
          while i < s.length() {
            let c = s.code_unit_at(i).to_int()
            if !is_ascii_digit(c) {
              raise InvalidArgument("int parse error")
            }
            acc = acc * 10L + (c - 48).to_int64()
            i = i + 1
          }
          VInt(if neg { -acc } else { acc })
        }
        _ => raise NoSuchOverload("int")
      }
    }
    "uint" => {
      if args.length() != 1 {
        raise InvalidArgument("uint expects 1 arg")
      }
      match args[0] {
        VUint(u) => VUint(u)
        VInt(n) => {
          if n < 0L {
            raise InvalidArgument("negative uint")
          }
          VUint(n.reinterpret_as_uint64())
        }
        VDouble(d) => VUint(d.to_int64().reinterpret_as_uint64())
        _ => raise NoSuchOverload("uint")
      }
    }
    "double" => {
      if args.length() != 1 {
        raise InvalidArgument("double expects 1 arg")
      }
      match args[0] {
        VDouble(d) => VDouble(d)
        VInt(n) => VDouble(n.to_double())
        VUint(u) => VDouble(u.to_double())
        _ => raise NoSuchOverload("double")
      }
    }
    "string" => {
      if args.length() != 1 {
        raise InvalidArgument("string expects 1 arg")
      }
      match args[0] {
        VString(s) => VString(s)
        VInt(n) => VString(n.to_string())
        VUint(u) => VString(u.to_string())
        VSmall(TagTrue) => VString("true")
        VSmall(TagFalse) => VString("false")
        VSmall(TagNull) => VString("null")
        _ => raise NoSuchOverload("string")
      }
    }
    "duration" => {
      if args.length() != 1 {
        raise InvalidArgument("duration expects 1 arg")
      }
      VDuration(parse_cel_duration(args[0].as_string()))
    }
    "timestamp" => {
      if args.length() != 1 {
        raise InvalidArgument("timestamp expects 1 arg")
      }
      VTimestamp(parse_rfc3339(args[0].as_string()))
    }
    "cidrContains" => {
      if args.length() != 2 {
        raise InvalidArgument("cidrContains expects 2 args")
      }
      cel_bool(ipv4_cidr_contains(args[0].as_string(), args[1].as_string()))
    }
    "matches" => {
      if args.length() != 2 {
        raise InvalidArgument("matches expects 2 args")
      }
      cel_bool(cel_regex_matches(args[0].as_string(), args[1].as_string()))
    }
    "semverCompare" => {
      if args.length() != 2 {
        raise InvalidArgument("semverCompare expects 2 args")
      }
      VInt(semver_compare(args[0].as_string(), args[1].as_string()))
    }
    _ => raise NoSuchOverload(name)
  }
}

fn eval_method_call(
  target : CelVal,
  name : String,
  args : Array[CelVal],
) -> CelVal raise CelRuntimeError {
  match (target, name) {
    (VString(s), "startsWith") => {
      if args.length() != 1 {
        raise InvalidArgument("startsWith")
      }
      cel_bool(str_starts_with(s, args[0].as_string()))
    }
    (VString(s), "endsWith") => {
      if args.length() != 1 {
        raise InvalidArgument("endsWith")
      }
      cel_bool(str_ends_with(s, args[0].as_string()))
    }
    (VString(s), "contains") => {
      if args.length() != 1 {
        raise InvalidArgument("contains")
      }
      cel_bool(str_index_of(s, args[0].as_string()) >= 0)
    }
    (VString(s), "matches") => {
      if args.length() != 1 {
        raise InvalidArgument("matches")
      }
      cel_bool(cel_regex_matches(s, args[0].as_string()))
    }
    (VString(s), "indexOf") => {
      if args.length() != 1 {
        raise InvalidArgument("indexOf")
      }
      VInt(str_index_of(s, args[0].as_string()).to_int64())
    }
    (VString(s), "lowerAscii") => VString(str_lower_ascii(s))
    (VString(s), "upperAscii") => VString(str_upper_ascii(s))
    (VString(s), "trim") => VString(str_trim(s))
    (VString(s), "split") => {
      if args.length() != 1 {
        raise InvalidArgument("split")
      }
      let parts = str_split(s, args[0].as_string())
      let out : Array[CelVal] = []
      for i = 0; i < parts.length(); i = i + 1 {
        out.push(VString(parts[i]))
      }
      VList(out)
    }
    (VString(s), "replace") => {
      if args.length() != 2 {
        raise InvalidArgument("replace")
      }
      VString(str_replace(s, args[0].as_string(), args[1].as_string()))
    }
    (VString(s), "substring") => {
      if args.length() == 1 {
        let start = args[0].as_int().to_int()
        VString(str_slice(s, start, s.length()))
      } else if args.length() == 2 {
        let start = args[0].as_int().to_int()
        let end = args[1].as_int().to_int()
        VString(str_slice(s, start, end))
      } else {
        raise InvalidArgument("substring")
      }
    }
    (VString(s), "size") => VInt(s.length().to_int64())
    (VList(xs), "size") => VInt(xs.length().to_int64())
    (VMap(m), "size") => VInt(m.size().to_int64())
    (VList(xs), "join") => {
      let sep = if args.length() == 1 { args[0].as_string() } else { "" }
      let buf = StringBuilder::new(size_hint=32)
      for i = 0; i < xs.length(); i = i + 1 {
        if i > 0 {
          buf.write_string(sep)
        }
        buf.write_string(xs[i].as_string())
      }
      VString(buf.to_string())
    }
    (VTimestamp(ts), "getHours") => VInt(((ts % 86400L) + 86400L) % 86400L / 3600L)
    (VTimestamp(ts), "getDayOfWeek") => {
      // 1970-01-01 was Thursday (4); Sunday=0..Saturday=6
      let days = ts / 86400L
      VInt(((days + 4L) % 7L + 7L) % 7L)
    }
    (VDuration(ms), "getSeconds") => VInt(ms / 1000L)
    _ => raise NoSuchOverload(name)
  }
}

fn compile_rule(
  reg : TypeRegistry,
  id : String,
  domain : String,
  source : String,
) -> CompiledRule raise {
  let ast = parse_cel(source)
  let scope = if domain == "envoy" {
    TypeScope::root_envoy()
  } else {
    TypeScope::root_k8s()
  }
  let inferred_type = typecheck_expr(reg, scope, ast)
  let ast_nodes = count_ast_nodes(ast)
  let eval_fn = compile_ast(ast)
  { id, domain, ast, inferred_type, ast_nodes, eval_fn }
}
