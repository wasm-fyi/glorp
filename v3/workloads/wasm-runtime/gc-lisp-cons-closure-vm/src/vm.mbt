// Tail-Call-Optimized (TCO) Lexical Scheme VM with WasmGC EnvFrame chains,
// Closure Invocation, and Structured Exception Handling (`guard` / `raise`).

pub struct SchemeVm {
  syms : SymbolTable
  global_env : EnvFrame
  macros : @hashmap.HashMap[Int, Closure]
  metrics : VmMetrics
}

pub fn SchemeVm::new() -> SchemeVm {
  let syms = SymbolTable::new()
  let global_env = EnvFrame::new(None)
  let macros : @hashmap.HashMap[Int, Closure] = @hashmap.HashMap([])
  let metrics = VmMetrics::new()
  let vm : SchemeVm = { syms, global_env, macros, metrics }
  register_primitives(vm)
  vm
}

fn bind_closure_frame(
  cl : Closure,
  args : Array[SVal],
  metrics : VmMetrics,
) -> EnvFrame raise SchemeError {
  let needed = cl.params.length()
  if cl.rest_param < 0 {
    if args.length() != needed {
      raise ArityError("closure arity mismatch")
    }
  } else if args.length() < needed {
    raise ArityError("variadic closure requires more arguments")
  }
  let frame = EnvFrame::new(Some(cl.env))
  for i = 0; i < needed; i = i + 1 {
    frame.bind(cl.params[i], args[i])
  }
  if cl.rest_param >= 0 {
    let rest_arr : Array[SVal] = Array(capacity=args.length() - needed)
    for i = needed; i < args.length(); i = i + 1 {
      rest_arr.push(args[i])
    }
    frame.bind(cl.rest_param, list_from_array(rest_arr, metrics))
  }
  frame
}

fn error_to_sval(err : SchemeError, syms : SymbolTable, metrics : VmMetrics) -> SVal {
  match err {
    UserRaise(v) => v
    DivByZero =>
      make_cons(
        VSym(syms.intern("div-by-zero")),
        make_cons(VStr("division by zero"), VNil, metrics),
        metrics,
      )
    UnboundVar(sym) =>
      make_cons(
        VSym(syms.intern("unbound-var")),
        make_cons(VSym(sym), VNil, metrics),
        metrics,
      )
    TypeError(msg) =>
      make_cons(
        VSym(syms.intern("type-error")),
        make_cons(VStr(msg), VNil, metrics),
        metrics,
      )
    ArityError(msg) =>
      make_cons(
        VSym(syms.intern("arity-error")),
        make_cons(VStr(msg), VNil, metrics),
        metrics,
      )
    SyntaxError(msg) =>
      make_cons(
        VSym(syms.intern("syntax-error")),
        make_cons(VStr(msg), VNil, metrics),
        metrics,
      )
  }
}

pub fn SchemeVm::apply_closure_direct(
  self : SchemeVm,
  cl : Closure,
  args : Array[SVal],
) -> SVal raise SchemeError {
  let frame = bind_closure_frame(cl, args, self.metrics)
  let n = cl.body.length()
  if n == 0 {
    return VVoid
  }
  for i = 0; i < n - 1; i = i + 1 {
    ignore(self.eval(cl.body[i], frame))
  }
  self.eval(cl.body[n - 1], frame)
}

pub fn SchemeVm::apply_value(
  self : SchemeVm,
  proc : SVal,
  args : Array[SVal],
) -> SVal raise SchemeError {
  match proc {
    VPrim(_, fn_ref) => fn_ref(args)
    VClosure(cl) => self.apply_closure_direct(cl, args)
    _ => raise TypeError("attempted to call non-procedure value")
  }
}

// Tail-Call-Optimized evaluator loop: tail positions in `if`, `begin`, `let`,
// `letrec`, and closure calls update `(cur_expr, cur_env)` in-place without
// growing the Wasm call stack.
pub fn SchemeVm::eval(
  self : SchemeVm,
  expr : Expr,
  env : EnvFrame,
) -> SVal raise SchemeError {
  let mut cur_expr = expr
  let mut cur_env = env

  while true {
    match cur_expr {
      ELit(v) => return v
      EVar(sym) => return cur_env.lookup(sym, self.metrics)
      EIf(cond, t_br, e_br) => {
        let cv = self.eval(cond, cur_env)
        cur_expr = if is_truthy(cv) { t_br } else { e_br }
      }
      EBegin(stmts) => {
        let n = stmts.length()
        if n == 0 {
          return VVoid
        }
        for i = 0; i < n - 1; i = i + 1 {
          ignore(self.eval(stmts[i], cur_env))
        }
        cur_expr = stmts[n - 1]
      }
      ELambda(params, rest_param, body) => {
        let id = self.metrics.next_obj_id
        self.metrics.next_obj_id = id + 1
        self.metrics.closure_allocs = self.metrics.closure_allocs + 1
        return VClosure({
          id,
          params,
          rest_param,
          body,
          env: cur_env,
          is_macro: false,
        })
      }
      EDefine(sym, val_expr) => {
        let v = self.eval(val_expr, cur_env)
        cur_env.bind(sym, v)
        return VVoid
      }
      ESet(sym, val_expr) => {
        let v = self.eval(val_expr, cur_env)
        cur_env.set_var(sym, v)
        return VVoid
      }
      ELet(binds, body) => {
        let frame = EnvFrame::new(Some(cur_env))
        for i = 0; i < binds.length(); i = i + 1 {
          let v = self.eval(binds[i].1, cur_env)
          frame.bind(binds[i].0, v)
        }
        let n = body.length()
        if n == 0 {
          return VVoid
        }
        for i = 0; i < n - 1; i = i + 1 {
          ignore(self.eval(body[i], frame))
        }
        cur_env = frame
        cur_expr = body[n - 1]
      }
      ELetRec(binds, body) => {
        let frame = EnvFrame::new(Some(cur_env))
        // Pre-allocate placeholder slots so mutually recursive closures capture `frame`
        for i = 0; i < binds.length(); i = i + 1 {
          frame.bind(binds[i].0, VVoid)
        }
        for i = 0; i < binds.length(); i = i + 1 {
          let v = self.eval(binds[i].1, frame)
          frame.bind(binds[i].0, v)
        }
        let n = body.length()
        if n == 0 {
          return VVoid
        }
        for i = 0; i < n - 1; i = i + 1 {
          ignore(self.eval(body[i], frame))
        }
        cur_env = frame
        cur_expr = body[n - 1]
      }
      ECall(fn_expr, arg_exprs) => {
        let proc = self.eval(fn_expr, cur_env)
        let args : Array[SVal] = Array(capacity=arg_exprs.length())
        for i = 0; i < arg_exprs.length(); i = i + 1 {
          args.push(self.eval(arg_exprs[i], cur_env))
        }
        match proc {
          VPrim(_, fn_ref) => return fn_ref(args)
          VClosure(cl) => {
            let next_frame = bind_closure_frame(cl, args, self.metrics)
            let n = cl.body.length()
            if n == 0 {
              return VVoid
            }
            for i = 0; i < n - 1; i = i + 1 {
              ignore(self.eval(cl.body[i], next_frame))
            }
            // Proper tail-call transition!
            self.metrics.tail_calls = self.metrics.tail_calls + 1
            cur_env = next_frame
            cur_expr = cl.body[n - 1]
          }
          _ => raise TypeError("attempted to call non-procedure value")
        }
      }
      ERaise(val_expr) => {
        let payload = self.eval(val_expr, cur_env)
        raise UserRaise(payload)
      }
      EGuard(exn_var, clauses, body) => {
        let result : Result[SVal, SchemeError] = try {
          let n = body.length()
          let mut last : SVal = VVoid
          for i = 0; i < n; i = i + 1 {
            last = self.eval(body[i], cur_env)
          }
          Ok(last)
        } catch {
          err => Err(err)
        }
        match result {
          Ok(v) => return v
          Err(err) => {
            self.metrics.exceptions_caught = self.metrics.exceptions_caught + 1
            let err_val = error_to_sval(err, self.syms, self.metrics)
            let handler_env = EnvFrame::new(Some(cur_env))
            handler_env.bind(exn_var, err_val)
            for i = 0; i < clauses.length(); i = i + 1 {
              let (test_expr, cl_body) = clauses[i]
              if is_truthy(self.eval(test_expr, handler_env)) {
                let m = cl_body.length()
                if m == 0 {
                  return VVoid
                }
                for j = 0; j < m - 1; j = j + 1 {
                  ignore(self.eval(cl_body[j], handler_env))
                }
                cur_env = handler_env
                cur_expr = cl_body[m - 1]
                break
              }
              if i == clauses.length() - 1 {
                // No guard clause matched -> re-raise!
                raise err
              }
            }
          }
        }
      }
    }
  }
  VVoid
}

pub fn SchemeVm::run_source(self : SchemeVm, src : String) -> SVal raise SchemeError {
  let forms = read_program(src, self.syms, self.metrics)
  let mut last : SVal = VVoid
  for i = 0; i < forms.length(); i = i + 1 {
    let compiled = compile_form(forms[i], self)
    last = self.eval(compiled, self.global_env)
  }
  last
}
