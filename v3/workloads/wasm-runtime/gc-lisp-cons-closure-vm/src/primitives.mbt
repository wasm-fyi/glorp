// R5RS Standard Primitive Library registered as typed MoonBit function references
// (`VPrim(id, (Array[SVal]) -> SVal raise SchemeError)`).

fn expect_int(v : SVal, op : String) -> Int raise SchemeError {
  match v {
    VFixnum(n) => n
    _ => raise TypeError(op + ": expected fixnum")
  }
}

fn expect_pair(v : SVal, op : String) -> Cons raise SchemeError {
  match v {
    VPair(c) => c
    _ => raise TypeError(op + ": expected pair")
  }
}

fn expect_vec(v : SVal, op : String) -> Array[SVal] raise SchemeError {
  match v {
    VVec(a) => a
    _ => raise TypeError(op + ": expected vector")
  }
}

fn expect_str(v : SVal, op : String) -> String raise SchemeError {
  match v {
    VStr(s) => s
    _ => raise TypeError(op + ": expected string")
  }
}

fn gcd_i32(a : Int, b : Int) -> Int {
  let mut x = if a < 0 { -a } else { a }
  let mut y = if b < 0 { -b } else { b }
  while y != 0 {
    let t = x % y
    x = y
    y = t
  }
  x
}

fn append_two(a : SVal, b : SVal, metrics : VmMetrics) -> SVal raise SchemeError {
  match a {
    VNil => b
    VPair(_) => {
      let arr = list_to_array(a)
      let mut acc = b
      let mut i = arr.length() - 1
      while i >= 0 {
        acc = make_cons(arr[i], acc, metrics)
        i = i - 1
      }
      acc
    }
    _ => raise TypeError("append: expected proper list")
  }
}

pub fn register_primitives(vm : SchemeVm) -> Unit {
  let env = vm.global_env
  let syms = vm.syms
  let metrics = vm.metrics
  let mut next_pid = 1

  let reg = fn(name : String, f : (Array[SVal]) -> SVal raise SchemeError) {
    let pid = next_pid
    next_pid = next_pid + 1
    env.bind(syms.intern(name), VPrim(pid, f))
  }

  // ---- Arithmetic ----
  reg("+", (args) => {
    let mut sum = 0
    for i = 0; i < args.length(); i = i + 1 {
      sum = sum + expect_int(args[i], "+")
    }
    fixnum(sum)
  })

  reg("-", (args) => {
    if args.length() == 0 {
      raise ArityError("- requires at least 1 arg")
    }
    let first = expect_int(args[0], "-")
    if args.length() == 1 {
      return fixnum(-first)
    }
    let mut acc = first
    for i = 1; i < args.length(); i = i + 1 {
      acc = acc - expect_int(args[i], "-")
    }
    fixnum(acc)
  })

  reg("*", (args) => {
    let mut prod = 1
    for i = 0; i < args.length(); i = i + 1 {
      prod = prod * expect_int(args[i], "*")
    }
    fixnum(prod)
  })

  reg("/", (args) => {
    if args.length() != 2 {
      raise ArityError("/ requires 2 args")
    }
    let a = expect_int(args[0], "/")
    let b = expect_int(args[1], "/")
    if b == 0 {
      raise DivByZero
    }
    fixnum(a / b)
  })

  reg("quotient", (args) => {
    if args.length() != 2 {
      raise ArityError("quotient requires 2 args")
    }
    let a = expect_int(args[0], "quotient")
    let b = expect_int(args[1], "quotient")
    if b == 0 {
      raise DivByZero
    }
    fixnum(a / b)
  })

  reg("remainder", (args) => {
    if args.length() != 2 {
      raise ArityError("remainder requires 2 args")
    }
    let a = expect_int(args[0], "remainder")
    let b = expect_int(args[1], "remainder")
    if b == 0 {
      raise DivByZero
    }
    fixnum(a % b)
  })

  reg("modulo", (args) => {
    if args.length() != 2 {
      raise ArityError("modulo requires 2 args")
    }
    let a = expect_int(args[0], "modulo")
    let b = expect_int(args[1], "modulo")
    if b == 0 {
      raise DivByZero
    }
    let r = a % b
    let m = if (r < 0 && b > 0) || (r > 0 && b < 0) { r + b } else { r }
    fixnum(m)
  })

  reg("abs", (args) => {
    if args.length() != 1 {
      raise ArityError("abs requires 1 arg")
    }
    let a = expect_int(args[0], "abs")
    fixnum(if a < 0 { -a } else { a })
  })

  reg("min", (args) => {
    if args.length() == 0 {
      raise ArityError("min requires >= 1 arg")
    }
    let mut m = expect_int(args[0], "min")
    for i = 1; i < args.length(); i = i + 1 {
      let v = expect_int(args[i], "min")
      if v < m {
        m = v
      }
    }
    fixnum(m)
  })

  reg("max", (args) => {
    if args.length() == 0 {
      raise ArityError("max requires >= 1 arg")
    }
    let mut m = expect_int(args[0], "max")
    for i = 1; i < args.length(); i = i + 1 {
      let v = expect_int(args[i], "max")
      if v > m {
        m = v
      }
    }
    fixnum(m)
  })

  reg("gcd", (args) => {
    let mut acc = 0
    for i = 0; i < args.length(); i = i + 1 {
      acc = gcd_i32(acc, expect_int(args[i], "gcd"))
    }
    fixnum(acc)
  })

  reg("bitwise-xor", (args) => {
    if args.length() != 2 {
      raise ArityError("bitwise-xor requires 2 args")
    }
    fixnum(expect_int(args[0], "bitwise-xor") ^ expect_int(args[1], "bitwise-xor"))
  })

  reg("bitwise-and", (args) => {
    if args.length() != 2 {
      raise ArityError("bitwise-and requires 2 args")
    }
    fixnum(expect_int(args[0], "bitwise-and") & expect_int(args[1], "bitwise-and"))
  })

  reg("arithmetic-shift", (args) => {
    if args.length() != 2 {
      raise ArityError("arithmetic-shift requires 2 args")
    }
    let x = expect_int(args[0], "arithmetic-shift")
    let s = expect_int(args[1], "arithmetic-shift")
    if s >= 0 {
      fixnum(x << (s & 31))
    } else {
      fixnum(x >> ((-s) & 31))
    }
  })

  // ---- Numeric Comparisons ----
  reg("=", (args) => {
    if args.length() < 2 {
      return VBool(true)
    }
    let mut prev = expect_int(args[0], "=")
    for i = 1; i < args.length(); i = i + 1 {
      let cur = expect_int(args[i], "=")
      if prev != cur {
        return VBool(false)
      }
      prev = cur
    }
    VBool(true)
  })

  reg("<", (args) => {
    if args.length() < 2 {
      return VBool(true)
    }
    let mut prev = expect_int(args[0], "<")
    for i = 1; i < args.length(); i = i + 1 {
      let cur = expect_int(args[i], "<")
      if !(prev < cur) {
        return VBool(false)
      }
      prev = cur
    }
    VBool(true)
  })

  reg("<=", (args) => {
    if args.length() < 2 {
      return VBool(true)
    }
    let mut prev = expect_int(args[0], "<=")
    for i = 1; i < args.length(); i = i + 1 {
      let cur = expect_int(args[i], "<=")
      if !(prev <= cur) {
        return VBool(false)
      }
      prev = cur
    }
    VBool(true)
  })

  reg(">", (args) => {
    if args.length() < 2 {
      return VBool(true)
    }
    let mut prev = expect_int(args[0], ">")
    for i = 1; i < args.length(); i = i + 1 {
      let cur = expect_int(args[i], ">")
      if !(prev > cur) {
        return VBool(false)
      }
      prev = cur
    }
    VBool(true)
  })

  reg(">=", (args) => {
    if args.length() < 2 {
      return VBool(true)
    }
    let mut prev = expect_int(args[0], ">=")
    for i = 1; i < args.length(); i = i + 1 {
      let cur = expect_int(args[i], ">=")
      if !(prev >= cur) {
        return VBool(false)
      }
      prev = cur
    }
    VBool(true)
  })

  reg("zero?", (args) => {
    if args.length() != 1 {
      raise ArityError("zero?")
    }
    VBool(expect_int(args[0], "zero?") == 0)
  })

  reg("positive?", (args) => {
    if args.length() != 1 {
      raise ArityError("positive?")
    }
    VBool(expect_int(args[0], "positive?") > 0)
  })

  reg("negative?", (args) => {
    if args.length() != 1 {
      raise ArityError("negative?")
    }
    VBool(expect_int(args[0], "negative?") < 0)
  })

  reg("even?", (args) => {
    if args.length() != 1 {
      raise ArityError("even?")
    }
    VBool((expect_int(args[0], "even?") & 1) == 0)
  })

  reg("odd?", (args) => {
    if args.length() != 1 {
      raise ArityError("odd?")
    }
    VBool((expect_int(args[0], "odd?") & 1) != 0)
  })

  // ---- Pairs & Lists (WasmGC Cons Cells) ----
  reg("cons", (args) => {
    if args.length() != 2 {
      raise ArityError("cons requires 2 args")
    }
    make_cons(args[0], args[1], metrics)
  })

  reg("car", (args) => {
    if args.length() != 1 {
      raise ArityError("car requires 1 arg")
    }
    expect_pair(args[0], "car").car
  })

  reg("cdr", (args) => {
    if args.length() != 1 {
      raise ArityError("cdr requires 1 arg")
    }
    expect_pair(args[0], "cdr").cdr
  })

  reg("set-car!", (args) => {
    if args.length() != 2 {
      raise ArityError("set-car! requires 2 args")
    }
    let p = expect_pair(args[0], "set-car!")
    p.car = args[1]
    VVoid
  })

  reg("set-cdr!", (args) => {
    if args.length() != 2 {
      raise ArityError("set-cdr! requires 2 args")
    }
    let p = expect_pair(args[0], "set-cdr!")
    p.cdr = args[1]
    VVoid
  })

  reg("caar", (args) => {
    if args.length() != 1 {
      raise ArityError("caar")
    }
    expect_pair(expect_pair(args[0], "caar").car, "caar").car
  })

  reg("cadr", (args) => {
    if args.length() != 1 {
      raise ArityError("cadr")
    }
    expect_pair(expect_pair(args[0], "cadr").cdr, "cadr").car
  })

  reg("cdar", (args) => {
    if args.length() != 1 {
      raise ArityError("cdar")
    }
    expect_pair(expect_pair(args[0], "cdar").car, "cdar").cdr
  })

  reg("cddr", (args) => {
    if args.length() != 1 {
      raise ArityError("cddr")
    }
    expect_pair(expect_pair(args[0], "cddr").cdr, "cddr").cdr
  })

  reg("caddr", (args) => {
    if args.length() != 1 {
      raise ArityError("caddr")
    }
    expect_pair(
      expect_pair(expect_pair(args[0], "caddr").cdr, "caddr").cdr,
      "caddr",
    ).car
  })

  reg("cadddr", (args) => {
    if args.length() != 1 {
      raise ArityError("cadddr")
    }
    let c1 = expect_pair(args[0], "cadddr").cdr
    let c2 = expect_pair(c1, "cadddr").cdr
    let c3 = expect_pair(c2, "cadddr").cdr
    expect_pair(c3, "cadddr").car
  })

  reg("list", (args) => { list_from_array(args, metrics) })

  reg("length", (args) => {
    if args.length() != 1 {
      raise ArityError("length requires 1 arg")
    }
    let mut cur = args[0]
    let mut n = 0
    while true {
      match cur {
        VNil => return fixnum(n)
        VPair(c) => {
          n = n + 1
          cur = c.cdr
        }
        _ => raise TypeError("length: expected proper list")
      }
    }
    fixnum(n)
  })

  reg("append", (args) => {
    if args.length() == 0 {
      return VNil
    }
    let mut acc = args[args.length() - 1]
    let mut i = args.length() - 2
    while i >= 0 {
      acc = append_two(args[i], acc, metrics)
      i = i - 1
    }
    acc
  })

  reg("reverse", (args) => {
    if args.length() != 1 {
      raise ArityError("reverse requires 1 arg")
    }
    let mut cur = args[0]
    let mut acc : SVal = VNil
    while true {
      match cur {
        VNil => return acc
        VPair(c) => {
          acc = make_cons(c.car, acc, metrics)
          cur = c.cdr
        }
        _ => raise TypeError("reverse: expected proper list")
      }
    }
    acc
  })

  reg("list-ref", (args) => {
    if args.length() != 2 {
      raise ArityError("list-ref requires 2 args")
    }
    let mut cur = args[0]
    let mut idx = expect_int(args[1], "list-ref")
    while idx > 0 {
      cur = expect_pair(cur, "list-ref").cdr
      idx = idx - 1
    }
    expect_pair(cur, "list-ref").car
  })

  reg("assoc", (args) => {
    if args.length() != 2 {
      raise ArityError("assoc requires 2 args")
    }
    let key = args[0]
    let mut cur = args[1]
    while true {
      match cur {
        VNil => return VBool(false)
        VPair(c) => {
          let entry = expect_pair(c.car, "assoc")
          if sval_equal(entry.car, key, 0) {
            return c.car
          }
          cur = c.cdr
        }
        _ => raise TypeError("assoc: malformed alist")
      }
    }
    VBool(false)
  })

  reg("member", (args) => {
    if args.length() != 2 {
      raise ArityError("member requires 2 args")
    }
    let key = args[0]
    let mut cur = args[1]
    while true {
      match cur {
        VNil => return VBool(false)
        VPair(c) =>
          if sval_equal(c.car, key, 0) {
            return cur
          } else {
            cur = c.cdr
          }
        _ => raise TypeError("member: malformed list")
      }
    }
    VBool(false)
  })

  // ---- Predicates & Equality ----
  reg("not", (args) => {
    if args.length() != 1 {
      raise ArityError("not requires 1 arg")
    }
    VBool(!is_truthy(args[0]))
  })

  reg("null?", (args) => {
    if args.length() != 1 {
      raise ArityError("null?")
    }
    match args[0] {
      VNil => VBool(true)
      _ => VBool(false)
    }
  })

  reg("pair?", (args) => {
    if args.length() != 1 {
      raise ArityError("pair?")
    }
    match args[0] {
      VPair(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("number?", (args) => {
    if args.length() != 1 {
      raise ArityError("number?")
    }
    match args[0] {
      VFixnum(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("boolean?", (args) => {
    if args.length() != 1 {
      raise ArityError("boolean?")
    }
    match args[0] {
      VBool(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("symbol?", (args) => {
    if args.length() != 1 {
      raise ArityError("symbol?")
    }
    match args[0] {
      VSym(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("string?", (args) => {
    if args.length() != 1 {
      raise ArityError("string?")
    }
    match args[0] {
      VStr(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("vector?", (args) => {
    if args.length() != 1 {
      raise ArityError("vector?")
    }
    match args[0] {
      VVec(_) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("procedure?", (args) => {
    if args.length() != 1 {
      raise ArityError("procedure?")
    }
    match args[0] {
      VClosure(_) | VPrim(_, _) => VBool(true)
      _ => VBool(false)
    }
  })

  reg("eq?", (args) => {
    if args.length() != 2 {
      raise ArityError("eq?")
    }
    VBool(sval_eq(args[0], args[1]))
  })

  reg("eqv?", (args) => {
    if args.length() != 2 {
      raise ArityError("eqv?")
    }
    VBool(sval_eq(args[0], args[1]))
  })

  reg("equal?", (args) => {
    if args.length() != 2 {
      raise ArityError("equal?")
    }
    VBool(sval_equal(args[0], args[1], 0))
  })

  // ---- Vectors ----
  reg("make-vector", (args) => {
    if args.length() < 1 || args.length() > 2 {
      raise ArityError("make-vector")
    }
    let n = expect_int(args[0], "make-vector")
    let fill : SVal = if args.length() == 2 { args[1] } else { fixnum(0) }
    let arr : Array[SVal] = Array(capacity=n)
    for _i = 0; _i < n; _i = _i + 1 {
      arr.push(fill)
    }
    VVec(arr)
  })

  reg("vector", (args) => {
    let arr : Array[SVal] = Array(capacity=args.length())
    for i = 0; i < args.length(); i = i + 1 {
      arr.push(args[i])
    }
    VVec(arr)
  })

  reg("vector-length", (args) => {
    if args.length() != 1 {
      raise ArityError("vector-length")
    }
    fixnum(expect_vec(args[0], "vector-length").length())
  })

  reg("vector-ref", (args) => {
    if args.length() != 2 {
      raise ArityError("vector-ref")
    }
    let v = expect_vec(args[0], "vector-ref")
    let i = expect_int(args[1], "vector-ref")
    if i < 0 || i >= v.length() {
      raise TypeError("vector-ref: index out of bounds")
    }
    v[i]
  })

  reg("vector-set!", (args) => {
    if args.length() != 3 {
      raise ArityError("vector-set!")
    }
    let v = expect_vec(args[0], "vector-set!")
    let i = expect_int(args[1], "vector-set!")
    if i < 0 || i >= v.length() {
      raise TypeError("vector-set!: index out of bounds")
    }
    v[i] = args[2]
    VVoid
  })

  reg("vector->list", (args) => {
    if args.length() != 1 {
      raise ArityError("vector->list")
    }
    list_from_array(expect_vec(args[0], "vector->list"), metrics)
  })

  reg("list->vector", (args) => {
    if args.length() != 1 {
      raise ArityError("list->vector")
    }
    VVec(list_to_array(args[0]))
  })

  // ---- Strings & Symbols ----
  reg("string-length", (args) => {
    if args.length() != 1 {
      raise ArityError("string-length")
    }
    fixnum(expect_str(args[0], "string-length").length())
  })

  reg("string-append", (args) => {
    let sb = StringBuilder()
    for i = 0; i < args.length(); i = i + 1 {
      sb.write_string(expect_str(args[i], "string-append"))
    }
    VStr(sb.to_string())
  })

  reg("symbol->string", (args) => {
    if args.length() != 1 {
      raise ArityError("symbol->string")
    }
    match args[0] {
      VSym(id) => VStr(syms.name_of(id))
      _ => raise TypeError("symbol->string: expected symbol")
    }
  })

  reg("string->symbol", (args) => {
    if args.length() != 1 {
      raise ArityError("string->symbol")
    }
    VSym(syms.intern(expect_str(args[0], "string->symbol")))
  })

  reg("number->string", (args) => {
    if args.length() != 1 {
      raise ArityError("number->string")
    }
    VStr(expect_int(args[0], "number->string").to_string())
  })

  // ---- Higher-order `apply` & `error` ----
  reg("apply", (args) => {
    if args.length() < 2 {
      raise ArityError("apply requires proc and list")
    }
    let proc = args[0]
    let call_args : Array[SVal] = []
    for i = 1; i < args.length() - 1; i = i + 1 {
      call_args.push(args[i])
    }
    let tail_list = list_to_array(args[args.length() - 1])
    for i = 0; i < tail_list.length(); i = i + 1 {
      call_args.push(tail_list[i])
    }
    vm.apply_value(proc, call_args)
  })

  reg("error", (args) => {
    let payload = list_from_array(args, metrics)
    raise UserRaise(payload)
  })
}
