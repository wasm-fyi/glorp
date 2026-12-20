// Streaming jq-subset compiler & VM over WasmGC typed-function-reference closures,
// tail-recursive stream dispatch, and native Wasm exception error recovery

fn collect_stream(
  op : StreamOp,
  input : JVal,
  env : JqEnv,
) -> Array[JVal] raise JqError {
  let out : Array[JVal] = []
  op(input, env, fn(v) { out.push(v) })
  out
}

fn eval_single_first(
  op : StreamOp,
  input : JVal,
  env : JqEnv,
) -> JVal raise JqError {
  let out = collect_stream(op, input, env)
  if out.length() > 0 {
    out[0]
  } else {
    JNull
  }
}

// Tail-recursive streaming helper over array indices (emits return_call in WasmGC!)
fn stream_array_tail(
  xs : Array[JVal],
  idx : Int,
  emit : (JVal) -> Unit raise JqError,
) -> Unit raise JqError {
  if idx >= xs.length() {
    return
  }
  emit(xs[idx])
  stream_array_tail(xs, idx + 1, emit)
}

// Tail-recursive streaming helper over object entry values
fn stream_obj_vals_tail(
  entries : Array[(String, JVal)],
  idx : Int,
  emit : (JVal) -> Unit raise JqError,
) -> Unit raise JqError {
  if idx >= entries.length() {
    return
  }
  let (_, v) = entries[idx]
  emit(v)
  stream_obj_vals_tail(entries, idx + 1, emit)
}

fn recurse_emit(v : JVal, emit : (JVal) -> Unit raise JqError) -> Unit raise JqError {
  emit(v)
  match v {
    JArr(xs) =>
      for i = 0; i < xs.length(); i = i + 1 {
        recurse_emit(xs[i], emit)
      }
    JObj(entries) =>
      for i = 0; i < entries.length(); i = i + 1 {
        let (_, val) = entries[i]
        recurse_emit(val, emit)
      }
    _ => ()
  }
}

fn walk_transform(
  v : JVal,
  fop : StreamOp,
  env : JqEnv,
) -> JVal raise JqError {
  let walked = match v {
    JArr(xs) => {
      let out : Array[JVal] = []
      for i = 0; i < xs.length(); i = i + 1 {
        out.push(walk_transform(xs[i], fop, env))
      }
      JArr(out)
    }
    JObj(entries) => {
      let out : Array[(String, JVal)] = []
      for i = 0; i < entries.length(); i = i + 1 {
        let (k, val) = entries[i]
        out.push((k, walk_transform(val, fop, env)))
      }
      JObj(out)
    }
    _ => v
  }
  eval_single_first(fop, walked, env)
}

fn jq_index_val(target : JVal, idx : JVal, opt : Bool) -> JVal raise JqError {
  match (target, idx) {
    (JNull, _) => JNull
    (JObj(entries), JStr(k)) =>
      match jobj_get(entries, k) {
        Some(v) => v
        None => JNull
      }
    (JArr(xs), JNum(n)) => {
      let mut i = n.to_int()
      if i < 0 {
        i = xs.length() + i
      }
      if i >= 0 && i < xs.length() {
        xs[i]
      } else {
        JNull
      }
    }
    _ =>
      if opt {
        JNull
      } else {
        raise IndexErr("cannot index " + target.type_name() + " with " + idx.type_name())
      }
  }
}

fn jq_slice_val(
  target : JVal,
  start_v : JVal?,
  end_v : JVal?,
  opt : Bool,
) -> JVal raise JqError {
  fn clamp_idx(raw : Int, len : Int) -> Int {
    let i = if raw < 0 { len + raw } else { raw }
    if i < 0 { 0 } else if i > len { len } else { i }
  }
  match target {
    JNull => JNull
    JArr(xs) => {
      let len = xs.length()
      let lo = match start_v {
        Some(JNum(n)) => clamp_idx(n.to_int(), len)
        _ => 0
      }
      let hi = match end_v {
        Some(JNum(n)) => clamp_idx(n.to_int(), len)
        _ => len
      }
      let out : Array[JVal] = []
      for i = lo; i < hi; i = i + 1 {
        out.push(xs[i])
      }
      JArr(out)
    }
    JStr(s) => {
      let len = s.length()
      let lo = match start_v {
        Some(JNum(n)) => clamp_idx(n.to_int(), len)
        _ => 0
      }
      let hi = match end_v {
        Some(JNum(n)) => clamp_idx(n.to_int(), len)
        _ => len
      }
      JStr(jq_str_slice(s, lo, hi))
    }
    _ =>
      if opt {
        JNull
      } else {
        raise TypeErr("cannot slice " + target.type_name())
      }
  }
}

fn sort_jvals_by(items : Array[JVal], keys : Array[JVal]) -> Array[JVal] {
  let n = items.length()
  let idx : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    idx.push(i)
  }
  idx.sort_by(fn(a, b) { jval_compare(keys[a], keys[b]) })
  let out : Array[JVal] = []
  for i = 0; i < n; i = i + 1 {
    out.push(items[idx[i]])
  }
  out
}

fn flatten_jval(xs : Array[JVal], depth : Int, out : Array[JVal]) -> Unit {
  for i = 0; i < xs.length(); i = i + 1 {
    match xs[i] {
      JArr(sub) =>
        if depth != 0 {
          flatten_jval(sub, if depth > 0 { depth - 1 } else { -1 }, out)
        } else {
          out.push(xs[i])
        }
      other => out.push(other)
    }
  }
}

// Compile JqFilter AST into WasmGC push-stream closure tree (typed-function-references!)
fn compile_filter(f : JqFilter) -> StreamOp {
  match f {
    FIdentity => fn(v, _env, emit) { emit(v) }
    FRecurse => fn(v, _env, emit) { recurse_emit(v, emit) }
    FLit(lit) => fn(_v, _env, emit) { emit(lit) }
    FVar(name) => fn(_v, env, emit) { emit(env.lookup_var(name)) }
    FNot => fn(v, _env, emit) { emit(JBool(!v.is_truthy())) }
    FNeg(inner) => {
      let cop = compile_filter(inner)
      fn(v, env, emit) {
        cop(v, env, fn(x) {
          match x {
            JNum(n) => emit(JNum(-n))
            _ => raise TypeErr("cannot negate " + x.type_name())
          }
        })
      }
    }
    FField(target, fname, opt) => {
      let top = compile_filter(target)
      fn(v, env, emit) {
        top(v, env, fn(tv) {
          match tv {
            JNull => emit(JNull)
            JObj(entries) =>
              match jobj_get(entries, fname) {
                Some(fv) => emit(fv)
                None => emit(JNull)
              }
            _ =>
              if !opt {
                raise IndexErr("cannot index " + tv.type_name() + " with string " + fname)
              }
          }
        })
      }
    }
    FIndex(target, idx_e, opt) => {
      let top = compile_filter(target)
      let iop = compile_filter(idx_e)
      fn(v, env, emit) {
        top(v, env, fn(tv) {
          iop(v, env, fn(iv) {
            emit(jq_index_val(tv, iv, opt))
          })
        })
      }
    }
    FSlice(target, s_opt, e_opt, opt) => {
      let top = compile_filter(target)
      let sop : StreamOp? = match s_opt {
        Some(se) => Some(compile_filter(se))
        None => None
      }
      let eop : StreamOp? = match e_opt {
        Some(ee) => Some(compile_filter(ee))
        None => None
      }
      fn(v, env, emit) {
        let sv : JVal? = match sop {
          Some(op) => Some(eval_single_first(op, v, env))
          None => None
        }
        let ev : JVal? = match eop {
          Some(op) => Some(eval_single_first(op, v, env))
          None => None
        }
        top(v, env, fn(tv) {
          emit(jq_slice_val(tv, sv, ev, opt))
        })
      }
    }
    FIter(target, opt) => {
      let top = compile_filter(target)
      fn(v, env, emit) {
        top(v, env, fn(tv) {
          match tv {
            JArr(xs) => stream_array_tail(xs, 0, emit)
            JObj(entries) => stream_obj_vals_tail(entries, 0, emit)
            _ =>
              if !opt {
                raise TypeErr("cannot iterate over " + tv.type_name())
              }
          }
        })
      }
    }
    FPipe(lhs, rhs) => {
      let lop = compile_filter(lhs)
      let rop = compile_filter(rhs)
      fn(v, env, emit) {
        lop(v, env, fn(mid) { rop(mid, env, emit) })
      }
    }
    FComma(lhs, rhs) => {
      let lop = compile_filter(lhs)
      let rop = compile_filter(rhs)
      fn(v, env, emit) {
        lop(v, env, emit)
        rop(v, env, emit)
      }
    }
    FAlt(lhs, rhs) => {
      let lop = compile_filter(lhs)
      let rop = compile_filter(rhs)
      fn(v, env, emit) {
        let emitted_truthy : Ref[Bool] = { val: false }
        lop(v, env, fn(x) {
          if x.is_truthy() {
            emitted_truthy.val = true
            emit(x)
          }
        })
        if !emitted_truthy.val {
          rop(v, env, emit)
        }
      }
    }
    FTryCatch(body, handler_opt) => {
      let bop = compile_filter(body)
      let hop : StreamOp? = match handler_opt {
        Some(he) => Some(compile_filter(he))
        None => None
      }
      fn(v, env, emit) {
        try bop(v, env, emit) catch {
          err =>
            match hop {
              Some(op) => {
                let msg = match err {
                  TypeErr(m) => m
                  DivByZero => "division by zero"
                  IndexErr(m) => m
                  UserErr(m) => m
                  UnknownFunc(m) => m
                  ParseErr(_, m) => m
                  LimitReached => "limit"
                }
                op(JStr(msg), env, emit)
              }
              None => ()
            }
        }
      }
    }
    FArrayCons(inner_opt) =>
      match inner_opt {
        None => fn(_v, _env, emit) { emit(JArr([])) }
        Some(inner) => {
          let iop = compile_filter(inner)
          fn(v, env, emit) {
            let arr = collect_stream(iop, v, env)
            emit(JArr(arr))
          }
        }
      }
    FObjCons(pairs) => {
      let compiled : Array[(ObjKey, StreamOp?, StreamOp)] = []
      for i = 0; i < pairs.length(); i = i + 1 {
        let (k, ve) = pairs[i]
        let kop : StreamOp? = match k {
          StaticKey(_) => None
          ExprKey(ke) => Some(compile_filter(ke))
        }
        compiled.push((k, kop, compile_filter(ve)))
      }
      fn(v, env, emit) {
        // Cartesian product across value streams if any key/value yields multiple items
        fn build_obj_at(
          idx : Int,
          acc : Array[(String, JVal)],
        ) -> Unit raise JqError {
          if idx >= compiled.length() {
            emit(JObj(acc))
            return
          }
          let (key_spec, kop_opt, vop) = compiled[idx]
          let key_str = match (key_spec, kop_opt) {
            (StaticKey(s), _) => s
            (_, Some(kop)) =>
              match eval_single_first(kop, v, env) {
                JStr(s) => s
                other => jval_to_display_str(other)
              }
            _ => ""
          }
          vop(v, env, fn(vv) {
            let next_acc = jobj_set_clone(acc, key_str, vv)
            build_obj_at(idx + 1, next_acc)
          })
        }
        build_obj_at(0, [])
      }
    }
    FIf(cond, then_b, else_b) => {
      let cop = compile_filter(cond)
      let top = compile_filter(then_b)
      let eop = compile_filter(else_b)
      fn(v, env, emit) {
        cop(v, env, fn(cv) {
          if cv.is_truthy() {
            top(v, env, emit)
          } else {
            eop(v, env, emit)
          }
        })
      }
    }
    FBinary(op, lhs, rhs) => {
      let lop = compile_filter(lhs)
      let rop = compile_filter(rhs)
      match op {
        BAnd =>
          fn(v, env, emit) {
            lop(v, env, fn(lv) {
              if !lv.is_truthy() {
                emit(JBool(false))
              } else {
                rop(v, env, fn(rv) { emit(JBool(rv.is_truthy())) })
              }
            })
          }
        BOr =>
          fn(v, env, emit) {
            lop(v, env, fn(lv) {
              if lv.is_truthy() {
                emit(JBool(true))
              } else {
                rop(v, env, fn(rv) { emit(JBool(rv.is_truthy())) })
              }
            })
          }
        _ =>
          fn(v, env, emit) {
            rop(v, env, fn(rv) {
              lop(v, env, fn(lv) {
                let res = match op {
                  BAdd => jq_add(lv, rv)
                  BSub => jq_sub(lv, rv)
                  BMul => jq_mul(lv, rv)
                  BDiv => jq_div(lv, rv)
                  BMod => jq_mod(lv, rv)
                  BEq => JBool(jval_equals(lv, rv))
                  BNe => JBool(!jval_equals(lv, rv))
                  BLt => JBool(jval_compare(lv, rv) < 0)
                  BLe => JBool(jval_compare(lv, rv) <= 0)
                  BGt => JBool(jval_compare(lv, rv) > 0)
                  BGe => JBool(jval_compare(lv, rv) >= 0)
                  _ => JNull
                }
                emit(res)
              })
            })
          }
      }
    }
    FAsBind(expr, vname, body) => {
      let eop = compile_filter(expr)
      let bop = compile_filter(body)
      fn(v, env, emit) {
        eop(v, env, fn(bound) {
          bop(v, env.bind_var(vname, bound), emit)
        })
      }
    }
    FDef(name, params, body, next) => {
      let nop = compile_filter(next)
      fn(v, env, emit) {
        let fdef : FuncDef = { name, params, body, closure_env: env }
        nop(v, env.bind_func(fdef), emit)
      }
    }
    FReduce(gen, vname, init_e, upd_e) => {
      let gop = compile_filter(gen)
      let iop = compile_filter(init_e)
      let uop = compile_filter(upd_e)
      fn(v, env, emit) {
        let acc : Ref[JVal] = { val: eval_single_first(iop, v, env) }
        gop(v, env, fn(item) {
          let child = env.bind_var(vname, item)
          acc.val = eval_single_first(uop, acc.val, child)
        })
        emit(acc.val)
      }
    }
    FForeach(gen, vname, init_e, upd_e, ext_opt) => {
      let gop = compile_filter(gen)
      let iop = compile_filter(init_e)
      let uop = compile_filter(upd_e)
      let eop : StreamOp? = match ext_opt {
        Some(ee) => Some(compile_filter(ee))
        None => None
      }
      fn(v, env, emit) {
        let acc : Ref[JVal] = { val: eval_single_first(iop, v, env) }
        gop(v, env, fn(item) {
          let child = env.bind_var(vname, item)
          acc.val = eval_single_first(uop, acc.val, child)
          match eop {
            Some(op) => op(acc.val, child, emit)
            None => emit(acc.val)
          }
        })
      }
    }
    FInterp(nodes) => {
      let compiled : Array[(String?, StreamOp?)] = []
      for i = 0; i < nodes.length(); i = i + 1 {
        match nodes[i] {
          INLit(s) => compiled.push((Some(s), None))
          INExpr(e) => compiled.push((None, Some(compile_filter(e))))
        }
      }
      fn(v, env, emit) {
        let sb = StringBuilder(capacity=48)
        for i = 0; i < compiled.length(); i = i + 1 {
          let (lit, op_opt) = compiled[i]
          match (lit, op_opt) {
            (Some(s), _) => sb.write_string(s)
            (_, Some(op)) => {
              let pv = eval_single_first(op, v, env)
              sb.write_string(jval_to_display_str(pv))
            }
            _ => ()
          }
        }
        emit(JStr(sb.to_string()))
      }
    }
    FCall(name, args) => compile_call(name, args)
  }
}

fn compile_call(name : String, args : Array[JqFilter]) -> StreamOp {
  let cargs : Array[StreamOp] = []
  for i = 0; i < args.length(); i = i + 1 {
    cargs.push(compile_filter(args[i]))
  }
  fn(v, env, emit) {
    // Check user-defined functions first (supports recursion!)
    match env.lookup_func(name, args.length()) {
      Some(fdef) => {
        let mut call_env = fdef.closure_env.bind_func(fdef)
        for i = 0; i < fdef.params.length(); i = i + 1 {
          let p = fdef.params[i]
          if p.length() > 0 && p.code_unit_at(0).to_int() == 36 {
            let vname = jq_str_slice(p, 1, p.length())
            let pv = eval_single_first(cargs[i], v, env)
            call_env = call_env.bind_var(vname, pv)
          } else {
            let arg_fdef : FuncDef = {
              name: p,
              params: [],
              body: args[i],
              closure_env: env,
            }
            call_env = call_env.bind_func(arg_fdef)
          }
        }
        let body_op = compile_filter(fdef.body)
        body_op(v, call_env, emit)
        return
      }
      None => ()
    }

    // Built-in jq standard library functions
    match (name, cargs.length()) {
      ("empty", 0) => ()
      ("select", 1) => {
        let pred = cargs[0]
        pred(v, env, fn(cond) {
          if cond.is_truthy() {
            emit(v)
          }
        })
      }
      ("map", 1) => {
        let fop = cargs[0]
        match v {
          JArr(xs) => {
            let out : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              fop(xs[i], env, fn(r) { out.push(r) })
            }
            emit(JArr(out))
          }
          JObj(entries) => {
            let out : Array[JVal] = []
            for i = 0; i < entries.length(); i = i + 1 {
              let (_, val) = entries[i]
              fop(val, env, fn(r) { out.push(r) })
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("map requires array or object")
        }
      }
      ("map_values", 1) => {
        let fop = cargs[0]
        match v {
          JArr(xs) => {
            let out : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              let rs = collect_stream(fop, xs[i], env)
              if rs.length() > 0 {
                out.push(rs[0])
              }
            }
            emit(JArr(out))
          }
          JObj(entries) => {
            let out : Array[(String, JVal)] = []
            for i = 0; i < entries.length(); i = i + 1 {
              let (k, val) = entries[i]
              let rs = collect_stream(fop, val, env)
              if rs.length() > 0 {
                out.push((k, rs[0]))
              }
            }
            emit(JObj(out))
          }
          _ => raise TypeErr("map_values requires array or object")
        }
      }
      ("length", 0) =>
        match v {
          JNull => emit(JNum(0.0))
          JStr(s) => emit(JNum(s.length().to_double()))
          JArr(xs) => emit(JNum(xs.length().to_double()))
          JObj(es) => emit(JNum(es.length().to_double()))
          JNum(n) => emit(JNum(if n < 0.0 { -n } else { n }))
          _ => raise TypeErr("length not defined for " + v.type_name())
        }
      ("type", 0) => emit(JStr(v.type_name()))
      ("keys", 0) | ("keys_unsorted", 0) =>
        match v {
          JObj(entries) => {
            let ks : Array[String] = []
            for i = 0; i < entries.length(); i = i + 1 {
              let (k, _) = entries[i]
              ks.push(k)
            }
            if name == "keys" {
              ks.sort()
            }
            let out : Array[JVal] = []
            for i = 0; i < ks.length(); i = i + 1 {
              out.push(JStr(ks[i]))
            }
            emit(JArr(out))
          }
          JArr(xs) => {
            let out : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              out.push(JNum(i.to_double()))
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("keys requires object or array")
        }
      ("values", 0) =>
        match v {
          JNull => ()
          _ => emit(v)
        }
      ("objects", 0) =>
        match v {
          JObj(_) => emit(v)
          _ => ()
        }
      ("arrays", 0) =>
        match v {
          JArr(_) => emit(v)
          _ => ()
        }
      ("strings", 0) =>
        match v {
          JStr(_) => emit(v)
          _ => ()
        }
      ("numbers", 0) =>
        match v {
          JNum(_) => emit(v)
          _ => ()
        }
      ("has", 1) => {
        let kv = eval_single_first(cargs[0], v, env)
        match (v, kv) {
          (JObj(entries), JStr(k)) =>
            match jobj_get(entries, k) {
              Some(_) => emit(JBool(true))
              None => emit(JBool(false))
            }
          (JArr(xs), JNum(n)) => {
            let i = n.to_int()
            emit(JBool(i >= 0 && i < xs.length()))
          }
          _ => emit(JBool(false))
        }
      }
      ("contains", 1) => {
        let arg = eval_single_first(cargs[0], v, env)
        emit(JBool(jq_contains(v, arg)))
      }
      ("to_entries", 0) =>
        match v {
          JObj(entries) => {
            let out : Array[JVal] = []
            for i = 0; i < entries.length(); i = i + 1 {
              let (k, val) = entries[i]
              out.push(JObj([("key", JStr(k)), ("value", val)]))
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("to_entries requires object")
        }
      ("from_entries", 0) =>
        match v {
          JArr(xs) => {
            let mut out : Array[(String, JVal)] = []
            for i = 0; i < xs.length(); i = i + 1 {
              match xs[i] {
                JObj(es) => {
                  let k = match jobj_get(es, "key") {
                    Some(JStr(s)) => s
                    _ =>
                      match jobj_get(es, "name") {
                        Some(JStr(s)) => s
                        _ => raise TypeErr("from_entries missing key")
                      }
                  }
                  let val = match jobj_get(es, "value") {
                    Some(vv) => vv
                    None => JNull
                  }
                  out = jobj_set_clone(out, k, val)
                }
                _ => raise TypeErr("from_entries item must be object")
              }
            }
            emit(JObj(out))
          }
          _ => raise TypeErr("from_entries requires array")
        }
      ("with_entries", 1) => {
        let fop = cargs[0]
        match v {
          JObj(entries) => {
            let mut out : Array[(String, JVal)] = []
            for i = 0; i < entries.length(); i = i + 1 {
              let (k, val) = entries[i]
              let entry_obj = JObj([("key", JStr(k)), ("value", val)])
              fop(entry_obj, env, fn(res) {
                match res {
                  JObj(es) => {
                    let nk = match jobj_get(es, "key") {
                      Some(JStr(s)) => s
                      _ => k
                    }
                    let nv = match jobj_get(es, "value") {
                      Some(vv) => vv
                      None => JNull
                    }
                    out = jobj_set_clone(out, nk, nv)
                  }
                  _ => ()
                }
              })
            }
            emit(JObj(out))
          }
          _ => raise TypeErr("with_entries requires object")
        }
      }
      ("add", 0) =>
        match v {
          JArr(xs) => {
            if xs.length() == 0 {
              emit(JNull)
            } else {
              let mut acc = xs[0]
              for i = 1; i < xs.length(); i = i + 1 {
                acc = jq_add(acc, xs[i])
              }
              emit(acc)
            }
          }
          _ => raise TypeErr("add requires array")
        }
      ("any", 0) =>
        match v {
          JArr(xs) => {
            let mut found = false
            for i = 0; i < xs.length(); i = i + 1 {
              if xs[i].is_truthy() {
                found = true
                break
              }
            }
            emit(JBool(found))
          }
          _ => raise TypeErr("any requires array")
        }
      ("any", 1) => {
        let pred = cargs[0]
        match v {
          JArr(xs) => {
            let mut found = false
            for i = 0; i < xs.length(); i = i + 1 {
              if eval_single_first(pred, xs[i], env).is_truthy() {
                found = true
                break
              }
            }
            emit(JBool(found))
          }
          _ => raise TypeErr("any(f) requires array")
        }
      }
      ("all", 0) =>
        match v {
          JArr(xs) => {
            let mut ok = true
            for i = 0; i < xs.length(); i = i + 1 {
              if !xs[i].is_truthy() {
                ok = false
                break
              }
            }
            emit(JBool(ok))
          }
          _ => raise TypeErr("all requires array")
        }
      ("all", 1) => {
        let pred = cargs[0]
        match v {
          JArr(xs) => {
            let mut ok = true
            for i = 0; i < xs.length(); i = i + 1 {
              if !eval_single_first(pred, xs[i], env).is_truthy() {
                ok = false
                break
              }
            }
            emit(JBool(ok))
          }
          _ => raise TypeErr("all(f) requires array")
        }
      }
      ("sort", 0) =>
        match v {
          JArr(xs) => emit(JArr(sort_jvals_by(xs, xs)))
          _ => raise TypeErr("sort requires array")
        }
      ("sort_by", 1) => {
        let kop = cargs[0]
        match v {
          JArr(xs) => {
            let keys : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              keys.push(eval_single_first(kop, xs[i], env))
            }
            emit(JArr(sort_jvals_by(xs, keys)))
          }
          _ => raise TypeErr("sort_by requires array")
        }
      }
      ("group_by", 1) => {
        let kop = cargs[0]
        match v {
          JArr(xs) => {
            if xs.length() == 0 {
              emit(JArr([]))
            } else {
              let keys : Array[JVal] = []
              for i = 0; i < xs.length(); i = i + 1 {
                keys.push(eval_single_first(kop, xs[i], env))
              }
              let idx : Array[Int] = []
              for i = 0; i < xs.length(); i = i + 1 {
                idx.push(i)
              }
              idx.sort_by(fn(a, b) { jval_compare(keys[a], keys[b]) })
              let groups : Array[JVal] = []
              let mut cur_grp : Array[JVal] = [xs[idx[0]]]
              let mut cur_key = keys[idx[0]]
              for i = 1; i < idx.length(); i = i + 1 {
                let k = keys[idx[i]]
                if jval_equals(k, cur_key) {
                  cur_grp.push(xs[idx[i]])
                } else {
                  groups.push(JArr(cur_grp))
                  cur_grp = [xs[idx[i]]]
                  cur_key = k
                }
              }
              groups.push(JArr(cur_grp))
              emit(JArr(groups))
            }
          }
          _ => raise TypeErr("group_by requires array")
        }
      }
      ("unique", 0) =>
        match v {
          JArr(xs) => {
            let sorted = sort_jvals_by(xs, xs)
            let out : Array[JVal] = []
            for i = 0; i < sorted.length(); i = i + 1 {
              if out.length() == 0 || !jval_equals(out[out.length() - 1], sorted[i]) {
                out.push(sorted[i])
              }
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("unique requires array")
        }
      ("unique_by", 1) => {
        let kop = cargs[0]
        match v {
          JArr(xs) => {
            let keys : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              keys.push(eval_single_first(kop, xs[i], env))
            }
            let idx : Array[Int] = []
            for i = 0; i < xs.length(); i = i + 1 {
              idx.push(i)
            }
            idx.sort_by(fn(a, b) { jval_compare(keys[a], keys[b]) })
            let out : Array[JVal] = []
            let mut last_key : JVal? = None
            for i = 0; i < idx.length(); i = i + 1 {
              let k = keys[idx[i]]
              match last_key {
                Some(lk) =>
                  if !jval_equals(lk, k) {
                    out.push(xs[idx[i]])
                    last_key = Some(k)
                  }
                None => {
                  out.push(xs[idx[i]])
                  last_key = Some(k)
                }
              }
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("unique_by requires array")
        }
      }
      ("min", 0) | ("max", 0) =>
        match v {
          JArr(xs) =>
            if xs.length() == 0 {
              emit(JNull)
            } else {
              let mut best = xs[0]
              for i = 1; i < xs.length(); i = i + 1 {
                let cmp = jval_compare(xs[i], best)
                if (name == "min" && cmp < 0) || (name == "max" && cmp > 0) {
                  best = xs[i]
                }
              }
              emit(best)
            }
          _ => raise TypeErr("min/max requires array")
        }
      ("min_by", 1) | ("max_by", 1) => {
        let kop = cargs[0]
        match v {
          JArr(xs) =>
            if xs.length() == 0 {
              emit(JNull)
            } else {
              let mut best = xs[0]
              let mut best_k = eval_single_first(kop, xs[0], env)
              for i = 1; i < xs.length(); i = i + 1 {
                let k = eval_single_first(kop, xs[i], env)
                let cmp = jval_compare(k, best_k)
                if (name == "min_by" && cmp < 0) || (name == "max_by" && cmp > 0) {
                  best = xs[i]
                  best_k = k
                }
              }
              emit(best)
            }
          _ => raise TypeErr("min_by/max_by requires array")
        }
      }
      ("reverse", 0) =>
        match v {
          JArr(xs) => {
            let out : Array[JVal] = []
            for i = xs.length() - 1; i >= 0; i = i - 1 {
              out.push(xs[i])
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("reverse requires array")
        }
      ("flatten", 0) =>
        match v {
          JArr(xs) => {
            let out : Array[JVal] = []
            flatten_jval(xs, -1, out)
            emit(JArr(out))
          }
          _ => raise TypeErr("flatten requires array")
        }
      ("flatten", 1) => {
        let dv = eval_single_first(cargs[0], v, env)
        let depth = match dv {
          JNum(n) => n.to_int()
          _ => raise TypeErr("flatten depth must be number")
        }
        match v {
          JArr(xs) => {
            let out : Array[JVal] = []
            flatten_jval(xs, depth, out)
            emit(JArr(out))
          }
          _ => raise TypeErr("flatten requires array")
        }
      }
      ("first", 0) =>
        match v {
          JArr(xs) => emit(if xs.length() > 0 { xs[0] } else { JNull })
          _ => raise TypeErr("first requires array")
        }
      ("last", 0) =>
        match v {
          JArr(xs) => emit(if xs.length() > 0 { xs[xs.length() - 1] } else { JNull })
          _ => raise TypeErr("last requires array")
        }
      ("limit", 2) => {
        let nv = eval_single_first(cargs[0], v, env)
        let lim = match nv {
          JNum(n) => n.to_int()
          _ => raise TypeErr("limit count must be number")
        }
        if lim <= 0 {
          return
        }
        let count : Ref[Int] = { val: 0 }
        try
          (cargs[1])(v, env, fn(item) {
            if count.val >= lim {
              raise LimitReached
            }
            count.val = count.val + 1
            emit(item)
            if count.val >= lim {
              raise LimitReached
            }
          })
        catch {
          LimitReached => ()
          other => raise other
        }
      }
      ("range", 1) => {
        let hi = match eval_single_first(cargs[0], v, env) {
          JNum(n) => n.to_int()
          _ => raise TypeErr("range expects number")
        }
        for i = 0; i < hi; i = i + 1 {
          emit(JNum(i.to_double()))
        }
      }
      ("range", 2) => {
        let lo = match eval_single_first(cargs[0], v, env) {
          JNum(n) => n.to_int()
          _ => raise TypeErr("range expects number")
        }
        let hi = match eval_single_first(cargs[1], v, env) {
          JNum(n) => n.to_int()
          _ => raise TypeErr("range expects number")
        }
        for i = lo; i < hi; i = i + 1 {
          emit(JNum(i.to_double()))
        }
      }
      ("startswith", 1) => {
        let pfx = eval_single_first(cargs[0], v, env)
        match (v, pfx) {
          (JStr(s), JStr(p)) => emit(JBool(jq_starts_with(s, p)))
          _ => raise TypeErr("startswith requires strings")
        }
      }
      ("endswith", 1) => {
        let sfx = eval_single_first(cargs[0], v, env)
        match (v, sfx) {
          (JStr(s), JStr(p)) => emit(JBool(jq_ends_with(s, p)))
          _ => raise TypeErr("endswith requires strings")
        }
      }
      ("ltrimstr", 1) => {
        let pfx = eval_single_first(cargs[0], v, env)
        match (v, pfx) {
          (JStr(s), JStr(p)) =>
            if jq_starts_with(s, p) {
              emit(JStr(jq_str_slice(s, p.length(), s.length())))
            } else {
              emit(v)
            }
          _ => emit(v)
        }
      }
      ("rtrimstr", 1) => {
        let sfx = eval_single_first(cargs[0], v, env)
        match (v, sfx) {
          (JStr(s), JStr(p)) =>
            if jq_ends_with(s, p) {
              emit(JStr(jq_str_slice(s, 0, s.length() - p.length())))
            } else {
              emit(v)
            }
          _ => emit(v)
        }
      }
      ("split", 1) => {
        let sep = eval_single_first(cargs[0], v, env)
        match (v, sep) {
          (JStr(s), JStr(sp)) => {
            let parts = jq_str_split(s, sp)
            let out : Array[JVal] = []
            for i = 0; i < parts.length(); i = i + 1 {
              out.push(JStr(parts[i]))
            }
            emit(JArr(out))
          }
          _ => raise TypeErr("split requires strings")
        }
      }
      ("join", 1) => {
        let sep = match eval_single_first(cargs[0], v, env) {
          JStr(s) => s
          _ => raise TypeErr("join separator must be string")
        }
        match v {
          JArr(xs) => {
            let sb = StringBuilder(capacity=32)
            for i = 0; i < xs.length(); i = i + 1 {
              if i > 0 {
                sb.write_string(sep)
              }
              match xs[i] {
                JNull => ()
                other => sb.write_string(jval_to_display_str(other))
              }
            }
            emit(JStr(sb.to_string()))
          }
          _ => raise TypeErr("join requires array")
        }
      }
      ("ascii_downcase", 0) =>
        match v {
          JStr(s) => {
            let sb = StringBuilder(capacity=s.length())
            for i = 0; i < s.length(); i = i + 1 {
              let c = s.code_unit_at(i).to_int()
              if c >= 65 && c <= 90 {
                sb.write_char(Int::unsafe_to_char(c + 32))
              } else {
                sb.write_char(Int::unsafe_to_char(c))
              }
            }
            emit(JStr(sb.to_string()))
          }
          _ => raise TypeErr("ascii_downcase requires string")
        }
      ("ascii_upcase", 0) =>
        match v {
          JStr(s) => {
            let sb = StringBuilder(capacity=s.length())
            for i = 0; i < s.length(); i = i + 1 {
              let c = s.code_unit_at(i).to_int()
              if c >= 97 && c <= 122 {
                sb.write_char(Int::unsafe_to_char(c - 32))
              } else {
                sb.write_char(Int::unsafe_to_char(c))
              }
            }
            emit(JStr(sb.to_string()))
          }
          _ => raise TypeErr("ascii_upcase requires string")
        }
      ("tostring", 0) => emit(JStr(jval_to_display_str(v)))
      ("tonumber", 0) =>
        match v {
          JNum(_) => emit(v)
          JStr(s) => {
            let lex = JqLexer::new(s)
            emit(JNum(lex.read_num()))
          }
          _ => raise TypeErr("cannot convert to number")
        }
      ("floor", 0) =>
        match v {
          JNum(n) => emit(JNum(n.floor()))
          _ => raise TypeErr("floor requires number")
        }
      ("ceil", 0) =>
        match v {
          JNum(n) => emit(JNum(n.ceil()))
          _ => raise TypeErr("ceil requires number")
        }
      ("round", 0) =>
        match v {
          JNum(n) => emit(JNum(n.round()))
          _ => raise TypeErr("round requires number")
        }
      ("abs", 0) =>
        match v {
          JNum(n) => emit(JNum(if n < 0.0 { -n } else { n }))
          _ => raise TypeErr("abs requires number")
        }
      ("walk", 1) => emit(walk_transform(v, cargs[0], env))
      ("del", 1) =>
        match (v, args[0]) {
          (JObj(entries), FField(FIdentity, k, _)) => emit(JObj(jobj_del_clone(entries, k)))
          (JArr(xs), FIndex(FIdentity, FLit(JNum(n)), _)) => {
            let target_i = n.to_int()
            let out : Array[JVal] = []
            for i = 0; i < xs.length(); i = i + 1 {
              if i != target_i {
                out.push(xs[i])
              }
            }
            emit(JArr(out))
          }
          _ => emit(v)
        }
      ("error", 0) => raise UserErr(jval_to_display_str(v))
      ("error", 1) => {
        let msg = eval_single_first(cargs[0], v, env)
        raise UserErr(jval_to_display_str(msg))
      }
      _ => raise UnknownFunc(name)
    }
  }
}
