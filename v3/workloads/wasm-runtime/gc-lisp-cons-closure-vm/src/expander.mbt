// Macro Expander, Quasiquote Desugaring, and S-Expression -> Expr IR Compiler.

fn parse_formals(formals : SVal) -> (Array[Int], Int) raise SchemeError {
  let params : Array[Int] = []
  let mut cur = formals
  while true {
    match cur {
      VNil => return (params, -1)
      VSym(rest_id) => return (params, rest_id)
      VPair(c) =>
        match c.car {
          VSym(pid) => {
            params.push(pid)
            cur = c.cdr
          }
          _ => raise SyntaxError("lambda parameter must be a symbol")
        }
      _ => raise SyntaxError("malformed lambda parameter list")
    }
  }
  (params, -1)
}

fn expand_quasiquote(
  datum : SVal,
  depth : Int,
  syms : SymbolTable,
  metrics : VmMetrics,
) -> SVal raise SchemeError {
  match datum {
    VPair(c) => {
      // Check for (unquote x) at depth 0
      match c.car {
        VSym(s) if s == syms.sym_unquote => {
          let parts = list_to_array(datum)
          if parts.length() != 2 {
            raise SyntaxError("unquote expects 1 argument")
          }
          if depth == 0 {
            return parts[1]
          }
          return make_cons(
            VSym(syms.sym_list),
            make_cons(
              make_cons(
                VSym(syms.sym_quote),
                make_cons(VSym(syms.sym_unquote), VNil, metrics),
                metrics,
              ),
              make_cons(
                expand_quasiquote(parts[1], depth - 1, syms, metrics),
                VNil,
                metrics,
              ),
              metrics,
            ),
            metrics,
          )
        }
        VSym(s) if s == syms.sym_quasiquote => {
          let parts = list_to_array(datum)
          if parts.length() != 2 {
            raise SyntaxError("quasiquote expects 1 argument")
          }
          return make_cons(
            VSym(syms.sym_list),
            make_cons(
              make_cons(
                VSym(syms.sym_quote),
                make_cons(VSym(syms.sym_quasiquote), VNil, metrics),
                metrics,
              ),
              make_cons(
                expand_quasiquote(parts[1], depth + 1, syms, metrics),
                VNil,
                metrics,
              ),
              metrics,
            ),
            metrics,
          )
        }
        _ => ()
      }
      // Check if car is (unquote-splicing x) at depth 0
      match c.car {
        VPair(inner) =>
          match inner.car {
            VSym(s) if s == syms.sym_unquote_splicing && depth == 0 => {
              let parts = list_to_array(c.car)
              if parts.length() != 2 {
                raise SyntaxError("unquote-splicing expects 1 argument")
              }
              let rest_exp = expand_quasiquote(c.cdr, depth, syms, metrics)
              return make_cons(
                VSym(syms.sym_append),
                make_cons(
                  parts[1],
                  make_cons(rest_exp, VNil, metrics),
                  metrics,
                ),
                metrics,
              )
            }
            _ => ()
          }
        _ => ()
      }
      let car_exp = expand_quasiquote(c.car, depth, syms, metrics)
      let cdr_exp = expand_quasiquote(c.cdr, depth, syms, metrics)
      make_cons(
        VSym(syms.sym_cons),
        make_cons(car_exp, make_cons(cdr_exp, VNil, metrics), metrics),
        metrics,
      )
    }
    _ =>
      make_cons(
        VSym(syms.sym_quote),
        make_cons(datum, VNil, metrics),
        metrics,
      )
  }
}

pub fn compile_body(
  forms : Array[SVal],
  start_idx : Int,
  vm : SchemeVm,
) -> Array[Expr] raise SchemeError {
  let out : Array[Expr] = []
  for i = start_idx; i < forms.length(); i = i + 1 {
    out.push(compile_form(forms[i], vm))
  }
  out
}

fn compile_bindings(
  raw : SVal,
  vm : SchemeVm,
) -> Array[(Int, Expr)] raise SchemeError {
  let pairs = list_to_array(raw)
  let out : Array[(Int, Expr)] = Array(capacity=pairs.length())
  for i = 0; i < pairs.length(); i = i + 1 {
    let entry = list_to_array(pairs[i])
    if entry.length() != 2 {
      raise SyntaxError("let binding must be (sym expr)")
    }
    match entry[0] {
      VSym(sym) => out.push((sym, compile_form(entry[1], vm)))
      _ => raise SyntaxError("let binding target must be a symbol")
    }
  }
  out
}

pub fn compile_form(datum : SVal, vm : SchemeVm) -> Expr raise SchemeError {
  let syms = vm.syms
  match datum {
    VNil | VVoid | VBool(_) | VFixnum(_) | VStr(_) | VVec(_) => ELit(datum)
    VSym(id) => EVar(id)
    VClosure(_) | VPrim(_, _) => ELit(datum)
    VPair(pair) => {
      // Check for user-defined macro invocation first!
      match pair.car {
        VSym(head_sym) => {
          match vm.macros.get(head_sym) {
            Some(macro_cl) => {
              let raw_args = list_to_array(pair.cdr)
              vm.metrics.macro_expansions = vm.metrics.macro_expansions + 1
              let expanded = vm.apply_closure_direct(macro_cl, raw_args)
              return compile_form(expanded, vm)
            }
            None => ()
          }
          let items = list_to_array(datum)
          if head_sym == syms.sym_quote {
            if items.length() != 2 {
              raise SyntaxError("quote expects 1 argument")
            }
            return ELit(items[1])
          }
          if head_sym == syms.sym_quasiquote {
            if items.length() != 2 {
              raise SyntaxError("quasiquote expects 1 argument")
            }
            let expanded = expand_quasiquote(items[1], 0, syms, vm.metrics)
            return compile_form(expanded, vm)
          }
          if head_sym == syms.sym_if {
            if items.length() == 3 {
              return EIf(
                compile_form(items[1], vm),
                compile_form(items[2], vm),
                ELit(VVoid),
              )
            } else if items.length() == 4 {
              return EIf(
                compile_form(items[1], vm),
                compile_form(items[2], vm),
                compile_form(items[3], vm),
              )
            } else {
              raise SyntaxError("if expects 2 or 3 arguments")
            }
          }
          if head_sym == syms.sym_begin {
            return EBegin(compile_body(items, 1, vm))
          }
          if head_sym == syms.sym_lambda {
            if items.length() < 3 {
              raise SyntaxError("lambda requires formals and body")
            }
            let (params, rest_p) = parse_formals(items[1])
            let body = compile_body(items, 2, vm)
            return ELambda(params, rest_p, body)
          }
          if head_sym == syms.sym_define {
            if items.length() < 3 {
              raise SyntaxError("define requires target and value")
            }
            match items[1] {
              VSym(name) => return EDefine(name, compile_form(items[2], vm))
              VPair(sig) =>
                match sig.car {
                  VSym(fn_name) => {
                    let (params, rest_p) = parse_formals(sig.cdr)
                    let body = compile_body(items, 2, vm)
                    return EDefine(fn_name, ELambda(params, rest_p, body))
                  }
                  _ => raise SyntaxError("define function name must be symbol")
                }
              _ => raise SyntaxError("invalid define target")
            }
          }
          if head_sym == syms.sym_define_macro {
            if items.length() < 3 {
              raise SyntaxError("define-macro requires (name args...) body...")
            }
            match items[1] {
              VPair(sig) =>
                match sig.car {
                  VSym(macro_name) => {
                    let (params, rest_p) = parse_formals(sig.cdr)
                    let body = compile_body(items, 2, vm)
                    let id = vm.metrics.next_obj_id
                    vm.metrics.next_obj_id = id + 1
                    vm.metrics.closure_allocs = vm.metrics.closure_allocs + 1
                    let cl : Closure = {
                      id,
                      params,
                      rest_param: rest_p,
                      body,
                      env: vm.global_env,
                      is_macro: true,
                    }
                    vm.macros.set(macro_name, cl)
                    return ELit(VVoid)
                  }
                  _ => raise SyntaxError("define-macro name must be symbol")
                }
              _ => raise SyntaxError("define-macro expects (name params...)")
            }
          }
          if head_sym == syms.sym_set {
            if items.length() != 3 {
              raise SyntaxError("set! expects 2 arguments")
            }
            match items[1] {
              VSym(name) => return ESet(name, compile_form(items[2], vm))
              _ => raise SyntaxError("set! target must be symbol")
            }
          }
          if head_sym == syms.sym_let {
            if items.length() < 3 {
              raise SyntaxError("let requires bindings and body")
            }
            // Named let: (let loop ((i 0) (acc 1)) body...)
            match items[1] {
              VSym(loop_name) => {
                if items.length() < 4 {
                  raise SyntaxError("named let requires bindings and body")
                }
                let binds = compile_bindings(items[2], vm)
                let params : Array[Int] = Array(capacity=binds.length())
                let init_args : Array[Expr] = Array(capacity=binds.length())
                for i = 0; i < binds.length(); i = i + 1 {
                  params.push(binds[i].0)
                  init_args.push(binds[i].1)
                }
                let body = compile_body(items, 3, vm)
                let fn_expr = ELambda(params, -1, body)
                return ELetRec(
                  [(loop_name, fn_expr)],
                  [ECall(EVar(loop_name), init_args)],
                )
              }
              _ => {
                let binds = compile_bindings(items[1], vm)
                let body = compile_body(items, 2, vm)
                return ELet(binds, body)
              }
            }
          }
          if head_sym == syms.sym_let_star {
            if items.length() < 3 {
              raise SyntaxError("let* requires bindings and body")
            }
            let binds = compile_bindings(items[1], vm)
            let mut acc = EBegin(compile_body(items, 2, vm))
            let mut i = binds.length() - 1
            while i >= 0 {
              acc = ELet([binds[i]], [acc])
              i = i - 1
            }
            return acc
          }
          if head_sym == syms.sym_letrec {
            if items.length() < 3 {
              raise SyntaxError("letrec requires bindings and body")
            }
            let binds = compile_bindings(items[1], vm)
            let body = compile_body(items, 2, vm)
            return ELetRec(binds, body)
          }
          if head_sym == syms.sym_cond {
            let mut acc : Expr = ELit(VVoid)
            let mut i = items.length() - 1
            while i >= 1 {
              let clause = list_to_array(items[i])
              if clause.length() < 2 {
                raise SyntaxError("cond clause needs test and body")
              }
              let clause_body = EBegin(compile_body(clause, 1, vm))
              match clause[0] {
                VSym(s) if s == syms.sym_else => acc = clause_body
                _ => acc = EIf(compile_form(clause[0], vm), clause_body, acc)
              }
              i = i - 1
            }
            return acc
          }
          if head_sym == syms.sym_and {
            if items.length() == 1 {
              return ELit(VBool(true))
            }
            let mut acc = compile_form(items[items.length() - 1], vm)
            let mut i = items.length() - 2
            while i >= 1 {
              acc = EIf(compile_form(items[i], vm), acc, ELit(VBool(false)))
              i = i - 1
            }
            return acc
          }
          if head_sym == syms.sym_or {
            if items.length() == 1 {
              return ELit(VBool(false))
            }
            let mut acc = compile_form(items[items.length() - 1], vm)
            let mut i = items.length() - 2
            while i >= 1 {
              let tmp = syms.intern("__or_tmp_" + i.to_string())
              acc = ELet(
                [(tmp, compile_form(items[i], vm))],
                [EIf(EVar(tmp), EVar(tmp), acc)],
              )
              i = i - 1
            }
            return acc
          }
          if head_sym == syms.sym_raise {
            if items.length() != 2 {
              raise SyntaxError("raise expects 1 argument")
            }
            return ERaise(compile_form(items[1], vm))
          }
          if head_sym == syms.sym_guard {
            // (guard (exn_var (test1 expr1...) ... (else expr...)) body...)
            if items.length() < 3 {
              raise SyntaxError("guard requires (var clauses...) and body")
            }
            let spec = list_to_array(items[1])
            if spec.length() < 2 {
              raise SyntaxError("guard header needs variable and >=1 clause")
            }
            let exn_var = match spec[0] {
              VSym(s) => s
              _ => raise SyntaxError("guard variable must be symbol")
            }
            let clauses : Array[(Expr, Array[Expr])] = []
            for i = 1; i < spec.length(); i = i + 1 {
              let cl = list_to_array(spec[i])
              if cl.length() < 2 {
                raise SyntaxError("guard clause needs test and body")
              }
              let test_expr = match cl[0] {
                VSym(s) if s == syms.sym_else => ELit(VBool(true))
                _ => compile_form(cl[0], vm)
              }
              clauses.push((test_expr, compile_body(cl, 1, vm)))
            }
            let body = compile_body(items, 2, vm)
            return EGuard(exn_var, clauses, body)
          }
        }
        _ => ()
      }

      // Ordinary function application
      let items = list_to_array(datum)
      let fn_expr = compile_form(items[0], vm)
      let arg_exprs : Array[Expr] = Array(capacity=items.length() - 1)
      for i = 1; i < items.length(); i = i + 1 {
        arg_exprs.push(compile_form(items[i], vm))
      }
      ECall(fn_expr, arg_exprs)
    }
  }
}
