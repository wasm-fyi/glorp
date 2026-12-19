/// High-level CADR Lisp Macro-Instruction Evaluator & Benchmark Driver

/// Sum a CDR-coded list using tail-recursive microcode dispatch on PDL + A-memory accumulator.
pub fn eval_list_sum(
  vm : CadrMachine,
  lst : LispVal,
  a_slot : Int,
) -> Int64 raise CadrTrap {
  let mut cur = lst
  let mut acc = 0L
  while true {
    match cur {
      Nil => break
      Cons(_) => {
        let head = vm.car(cur)
        let n = head.as_fixnum()
        acc = acc + n.to_int64()
        vm.a_mem[a_slot] = acc
        cur = vm.cdr(cur)
      }
      _ => raise TypeMismatch("non-list tail in eval_list_sum")
    }
  }
  acc
}

/// Apply a CADR Closure (env-captured quadratic transform) across a CDR-coded list,
/// producing a fresh CDR-coded list.
pub fn map_closure_cdr_list(
  vm : CadrMachine,
  clos : LispVal,
  lst : LispVal,
) -> LispVal raise CadrTrap {
  let (fn_id, env) = match clos {
    Closure(fid, e) => (fid, e)
    _ => raise TypeMismatch("expected DTP-CLOSURE")
  }
  let k0 = env[0].as_fixnum()
  let k1 = env[1].as_fixnum()

  let out : Array[LispVal] = []
  let mut cur = lst
  while true {
    match cur {
      Nil => break
      Cons(_) => {
        let x = vm.car(cur).as_fixnum()
        vm.push_pdl(Fixnum(x))
        let popped = vm.pop_pdl().as_fixnum()
        let y = match fn_id {
          0 => (popped * popped + k0 * popped + k1) & 0xFFFF
          _ => ((popped * k0) ^ (popped >> 1) ^ k1) & 0xFFFF
        }
        out.push(Fixnum(y))
        cur = vm.cdr(cur)
      }
      _ => raise TypeMismatch("non-list in map_closure")
    }
  }
  vm.alloc_cdr_coded_list(out)
}

/// Append two lists, converting the first list's final CdrNil to CdrNormal via RPLACD.
pub fn nconc_lists(
  vm : CadrMachine,
  a : LispVal,
  b : LispVal,
) -> LispVal raise CadrTrap {
  match a {
    Nil => b
    Cons(_) => {
      let mut cur = a
      while true {
        let nxt = vm.cdr(cur)
        match nxt {
          Nil => {
            vm.rplacd(cur, b)
            break
          }
          Cons(_) => cur = nxt
          _ => raise TypeMismatch("improper list in nconc")
        }
      }
      a
    }
    _ => raise TypeMismatch("nconc expected list")
  }
}

/// Recursive Lisp AST evaluator using WasmGC variants + PDL call frames.
pub enum LispExpr {
  ELit(Int)
  EVar(String)
  EAdd(LispExpr, LispExpr)
  EMul(LispExpr, LispExpr)
  EIfNeg(LispExpr, LispExpr, LispExpr)
  ELet(String, LispExpr, LispExpr)
}

pub fn eval_expr(
  vm : CadrMachine,
  expr : LispExpr,
  env : Array[(String, LispVal)],
) -> LispVal raise CadrTrap {
  vm.micro_ops += 1L
  match expr {
    ELit(n) => Fixnum(n)
    EVar(name) => {
      for i = env.length() - 1; i >= 0; i = i - 1 {
        if env[i].0 == name {
          return env[i].1
        }
      }
      vm.lookup_sym(name)
    }
    EAdd(a, b) => {
      let va = eval_expr(vm, a, env).as_fixnum()
      let vb = eval_expr(vm, b, env).as_fixnum()
      vm.push_pdl(Fixnum(va + vb))
      vm.pop_pdl()
    }
    EMul(a, b) => {
      let va = eval_expr(vm, a, env).as_fixnum()
      let vb = eval_expr(vm, b, env).as_fixnum()
      Fixnum((va * vb) & 0x3FFF_FFFF)
    }
    EIfNeg(cond, t_br, f_br) => {
      let vc = eval_expr(vm, cond, env).as_fixnum()
      if vc < 0 {
        eval_expr(vm, t_br, env)
      } else {
        eval_expr(vm, f_br, env)
      }
    }
    ELet(name, rhs, body) => {
      let rv = eval_expr(vm, rhs, env)
      env.push((name, rv))
      let res = eval_expr(vm, body, env)
      let _ = env.pop()
      res
    }
  }
}

pub fn run_cadr_workload(vm : CadrMachine) -> Int64 {
  let _ = vm.intern("ALPHA", Fixnum(17))
  let _ = vm.intern("BETA", Fixnum(42))
  let _ = vm.intern("T", Truth)

  // Build initial CDR-coded list [1..64]
  let items : Array[LispVal] = []
  for i = 1; i <= 64; i = i + 1 {
    items.push(Fixnum(i * 3 + (i & 7)))
  }
  let list_a = vm.alloc_cdr_coded_list(items)
  vm.m_mem[0] = list_a

  let clos0 = Closure(0, [Fixnum(5), Fixnum(11)])
  let clos1 = Closure(1, [Fixnum(13), Fixnum(7)])
  vm.m_mem[1] = clos0
  vm.m_mem[2] = clos1

  let mut total = 0L
  for round = 0; round < 12; round = round + 1 {
    try {
      let mapped0 = map_closure_cdr_list(vm, vm.m_mem[1], vm.m_mem[0])
      let mapped1 = map_closure_cdr_list(vm, vm.m_mem[2], mapped0)
      vm.m_mem[3] = mapped1

      // Flip earlier cells to FromSpace and run incremental Baker GC scavenge!
      let cur_len = vm.cells.length()
      if cur_len > 64 {
        vm.baker_flip_and_scavenge(0, cur_len - 64, 48)
      }

      // Splice first two segments with destructive RPLACD (CdrNil -> CdrNormal)
      let sub_items : Array[LispVal] = [Fixnum(round + 10), Fixnum(round * 7 + 3)]
      let tail_list = vm.alloc_cdr_coded_list(sub_items)
      let joined = nconc_lists(vm, vm.m_mem[3], tail_list)

      let s = eval_list_sum(vm, joined, round & 15)
      total = total + s

      // Exercise microcoded type-dispatch & CdrError trap recovery every 3 rounds
      if round % 3 == 0 {
        let _ = vm.car(Fixnum(99)) // triggers TypeMismatch trap!
      }
    } catch {
      CadrTrap::TypeMismatch(_) => {
        vm.traps_caught += 1
        total = total ^ 0x1357L
      }
      CadrTrap::CdrErrorTrap(_) => {
        vm.traps_caught += 1
        total = total ^ 0x2468L
      }
      CadrTrap::UnboundSymbol(_) => {
        vm.traps_caught += 1
      }
      CadrTrap::StackUnderflow => {
        vm.traps_caught += 1
      }
    }
  }

  // Exercise CdrError trap explicitly on an evacuated FromSpace stub
  try {
    let trap_cell = vm.alloc_cell(Fixnum(1), CdrError, Nil)
    let _ = vm.cdr(Cons(trap_cell))
  } catch {
    CadrTrap::CdrErrorTrap(_) => {
      vm.traps_caught += 1
    }
    _ => ()
  }

  // Exercise UnboundSymbol trap + nested AST evaluation
  let ast = ELet(
    "x",
    EAdd(EVar("ALPHA"), EVar("BETA")),
    EIfNeg(
      EAdd(EVar("x"), ELit(-100)),
      EMul(EVar("x"), ELit(19)),
      EAdd(EVar("x"), ELit(7)),
    ),
  )
  let env : Array[(String, LispVal)] = []
  try {
    let v = eval_expr(vm, ast, env).as_fixnum()
    total = total + v.to_int64()
    let _ = eval_expr(vm, EVar("NO_SUCH_SYM"), env)
  } catch {
    CadrTrap::UnboundSymbol(_) => {
      vm.traps_caught += 1
    }
    _ => ()
  }

  total
}
